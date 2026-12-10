require "test_helper"

# "Ask Kyle to change something" (#544): admins and pizza chefs send a request
# from the page they're on; Kyle's reply shows under it.
class ChangeRequestsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    Setting.homepage = "marketing"
    @chef = User.create!(first_name: "Ezra", last_name: "Chef", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  def teardown
    Setting.homepage = "menu"
  end

  PICTURE = "data:image/jpeg;base64,#{Base64.strict_encode64(Rails.root.join('test/fixtures/files/pizza.jpg').binread)}".freeze

  # the widget's script tag (the partial's own name shows up in dev comments)
  BUTTON = %r{<script[^>]+ask_kyle}

  def send_request(**over)
    post "/change_requests", as: :json, params: {
      page: "/admin/pizza?week=1", link: "http://www.example.com/admin/pizza#y=120", body: "The Move button is too small",
      view: "0,120", viewport: "390x844", strokes: 1, image: PICTURE,
      pins: [ { x: 100, y: 300.26, id: "#orders > button", label: "Move" } ]
    }.merge(over)
  end

  test "the button is on the pages admins and chefs use, and nobody else gets it" do
    sign_in users(:russell)
    %w[/ /about /menu /admin /admin/marketing_site /admin/pizza].each do |path|
      get path
      follow_redirect! while response.redirect?
      assert_response :success, path
      assert_match(BUTTON, response.body, path)
    end
    sign_out :user

    sign_in @chef
    %w[/ /menu /admin/pizza].each do |path|
      get path
      follow_redirect! while response.redirect?
      assert_match(BUTTON, response.body, path)
    end
    sign_out :user

    [ nil, users(:ljf) ].each do |user|
      sign_in user if user
      %w[/ /contact /menu].each do |path|
        get path
        assert_no_match(BUTTON, response.body, path)
      end
    end
  end

  test "a chef sends a request with a circled spot and sees Kyle's reply there" do
    sign_in @chef
    assert_difference -> { ChangeRequest.count }, 1 do
      send_request
    end
    assert_response :created
    request = ChangeRequest.last
    assert_equal @chef, request.user
    assert_equal "/admin/pizza", request.page
    assert_equal "390x844", request.viewport
    assert_equal [ { "n" => 1, "x" => 100.0, "y" => 300.3, "id" => "#orders > button", "label" => "Move" } ], request.pins
    assert request.picture.attached?
    assert request.open?

    get "/change_requests", params: { page: "/admin/pizza" }, as: :json
    mine = response.parsed_body["requests"].sole
    assert_equal "The Move button is too small", mine["body"]
    assert_equal true, mine["mine"]
    assert_equal true, mine["hasImage"]
    assert_nil mine["reply"]
    assert_equal "open", mine["status"]

    get "/change_requests/#{request.id}/picture"
    assert_response :success
    assert_equal "image/jpeg", response.media_type

    # Kyle (or the agent) replies, with the PR that did it
    request.reply!("Made it full width.", resolved_by: ChangeRequest.github_url(:pr, 545), require_link: true)
    get "/change_requests", params: { page: "/admin/pizza" }, as: :json
    mine = response.parsed_body["requests"].sole
    assert_equal "Made it full width.", mine["reply"]
    assert_equal "done", mine["status"]
    assert_equal "https://github.com/kylefritz/motzi/pull/545", mine["resolvedByUrl"]
    assert_equal "PR #545", mine["resolvedByLabel"]
  end

  test "each new request is emailed to Kyle alone, and to nobody when there's no Kyle user" do
    sign_in @chef
    assert_enqueued_emails(1) { send_request(body: "And the Cancel button") }
    perform_enqueued_jobs
    email = ActionMailer::Base.deliveries.last
    assert_equal [ User::KYLE_EMAIL ], email.to
    assert_nil email.cc
    assert_nil email.bcc
    assert_includes email.text_part.body.to_s, "And the Cancel button"
    assert_includes email.text_part.body.to_s, "http://www.example.com/admin/pizza#y=120"
    assert_equal 1, email.attachments.size
    # a request that's refused sends nothing
    assert_no_enqueued_emails { send_request(body: "", pins: [], strokes: 0, image: nil) }

    # no Kyle user: the request is stored, nothing is sent
    users(:kyle).update_columns(email: "someone-else@example.com")
    assert_difference -> { ChangeRequest.count }, 1 do
      assert_no_enqueued_emails { send_request }
    end
    assert_response :created
  end

  test "the agent's reply task refuses done without a PR or issue" do
    request = ChangeRequest.create!(user: @chef, page: "/admin/pizza", body: "The Move button is too small")
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("change_requests:reply")
    task = Rake::Task["change_requests:reply"]
    text64 = Base64.urlsafe_encode64("Made it full width.")

    error = assert_raises(SystemExit) do
      capture_io { task.reenable; task.invoke(request.id.to_s, "done", text64) }
    end
    assert_not error.success?
    assert request.reload.open?

    out, = capture_io { task.reenable; task.invoke(request.id.to_s, "done", text64, "pr", "545") }
    assert_match "https://github.com/kylefritz/motzi/pull/545", out
    assert_equal [ "done", "Made it full width.", "https://github.com/kylefritz/motzi/pull/545" ],
                 request.reload.values_at(:status, :reply, :resolved_by_url)

    link64 = Base64.urlsafe_encode64("https://github.com/kylefritz/motzi/issues/544")
    capture_io { task.reenable; task.invoke(request.id.to_s, "done", text64, "issue", link64) }
    assert_equal "https://github.com/kylefritz/motzi/issues/544", request.reload.resolved_by_url
  end

  test "a chef sees only their own requests; admins see everyone's" do
    russells = ChangeRequest.create!(user: users(:russell), page: "/menu", body: "Say we're closed the 24th", reply: "Done in #546", status: "done")
    russells.attach_picture(PICTURE)
    ezras = ChangeRequest.create!(user: @chef, page: "/menu", body: "Pizza tab first")

    sign_in @chef
    get "/change_requests", params: { page: "/menu" }, as: :json
    assert_equal [ ezras.id ], response.parsed_body["requests"].pluck("id")
    get "/change_requests/#{russells.id}/picture"
    assert_response :not_found
    sign_out :user

    sign_in users(:maya)
    get "/change_requests", params: { page: "/menu" }, as: :json
    assert_equal [ ezras.id, russells.id ], response.parsed_body["requests"].pluck("id")
    assert_equal [ "Ezra", "Russell" ], response.parsed_body["requests"].pluck("author")
    get "/change_requests/#{russells.id}/picture"
    assert_response :success
  end

  test "members and visitors can't send or read requests" do
    [ nil, users(:ljf) ].each do |user|
      sign_in user if user
      assert_no_difference -> { ChangeRequest.count } do
        send_request
      end
      assert_includes [ 401, 404 ], response.status
      get "/change_requests", params: { page: "/menu" }, as: :json
      assert_includes [ 401, 404 ], response.status
    end
  end

  test "an empty request is refused; a drawing alone is fine" do
    sign_in users(:russell)
    send_request(body: " ", pins: [], strokes: 0, image: nil)
    assert_response :unprocessable_entity
    send_request(body: "", pins: [])
    assert_response :created
  end

  test "Kyle reads and answers requests in admin" do
    request = ChangeRequest.create!(user: @chef, page: "/admin/pizza", body: "The Move button is too small",
                                    pins: [ { "n" => 1, "label" => "Move", "id" => "#orders > button" } ], viewport: "390x844")
    request.attach_picture(PICTURE)
    sign_in users(:kyle)
    get "/admin/change_requests"
    assert_response :success
    assert_select "td", /The Move button is too small/
    get "/admin/change_requests/#{request.id}"
    assert_response :success
    assert_select "img[src='/change_requests/#{request.id}/picture']"
    assert_select "li", /1: Move/
    assert_select "form.cr-reply input[name=authenticity_token]", 1

    post "/admin/change_requests/#{request.id}/reply", params: { reply: "Done", status: "done", resolved_by: "soon" }
    assert_redirected_to "/admin/change_requests/#{request.id}"
    assert request.reload.open?, "a link that isn't a PR or issue sends nothing"

    post "/admin/change_requests/#{request.id}/reply", params: { reply: "Made it full width", status: "done", resolved_by: "545" }
    assert_redirected_to "/admin/change_requests/#{request.id}"
    assert_equal [ "Made it full width", "done", "https://github.com/kylefritz/motzi/pull/545" ],
                 request.reload.values_at(:reply, :status, :resolved_by_url)
    follow_redirect!
    assert_select "a[href='https://github.com/kylefritz/motzi/pull/545']", "PR #545"
    get "/admin/change_requests?scope=all"
    assert_select "td a[href='https://github.com/kylefritz/motzi/pull/545']", "PR #545"

    sign_out :user
    sign_in @chef
    get "/admin/change_requests"
    assert_redirected_to "/admin/pizza"
  end
end
