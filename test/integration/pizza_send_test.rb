require "test_helper"

# A pizza week with no bread menu (a closure, or the baker is away while pizza
# goes on): an admin emails the pizza menu itself, which opens it. With a bread
# menu, pizza still rides along in that week's email (#489).
class PizzaSendTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  def setup
    @menu = menus(:pizza_night) # Thu 12/10/2026, 26w50, orders close 4pm
    travel_to Time.zone.parse("2026-12-09 10:00")
    Setting.preorders_public = true
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  def teardown
    Setting.preorders_public = false
    travel_back
  end

  def subscribers
    User.receive_weekly_menu.count
  end

  # --- Menu ---

  test "with no bread menu that week, the pizza menu is emailed on its own and opens" do
    assert_nil @menu.weekly_menu
    assert @menu.emails_on_its_own?
    assert @menu.not_open_yet?
    assert_nil @menu.preorder_publish_error
    menus(:week2).make_current!

    assert_enqueued_with(job: SendWeeklyMenuJob, args: [ @menu.id ]) do
      assert_equal subscribers, @menu.publish_to_subscribers!
    end
    assert_equal Time.zone.now, @menu.reload.emailed_at
    refute @menu.not_open_yet?
    assert_equal :live, PizzaKitchen.status(@menu)
    assert_equal menus(:week2).id, Setting.menu_id, "a pizza menu isn't made current"
  end

  test "the pizza menu isn't emailed on its own when the week has a bread menu" do
    bread = email_pizza_week_menu!(emailed_at: nil)
    refute @menu.emails_on_its_own?

    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      error = assert_raises(Menu::PublishError) { @menu.publish_to_subscribers! }
      assert_equal "Pizza goes out in #{bread.name}'s email. Send that menu instead.", error.message
    end
    assert_nil @menu.reload.emailed_at
  end

  test "the pizza menu isn't emailed until pizza is on for customers" do
    Setting.preorders_public = false
    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      error = assert_raises(Menu::PublishError) { @menu.publish_to_subscribers! }
      assert_equal "Turn on pizza for customers first.", error.message
    end
    assert_nil @menu.reload.emailed_at
  end

  test "the pizza menu isn't emailed once ordering has closed" do
    travel_to Time.zone.parse("2026-12-10 16:01")
    refute @menu.can_publish?
    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      error = assert_raises(Menu::PublishError) { @menu.publish_to_subscribers! }
      assert_equal "Online ordering for this pizza menu has closed.", error.message
    end
  end

  test "a second send waits until the first has had time to go out" do
    assert_enqueued_jobs 2, only: SendWeeklyMenuJob do
      @menu.publish_to_subscribers!

      travel 2.minutes
      error = assert_raises(Menu::PublishError) { Menu.find(@menu.id).publish_to_subscribers! }
      assert_match(/emailed 2 minutes ago/, error.message)

      travel Menu::RESEND_WAIT
      Menu.find(@menu.id).publish_to_subscribers!
    end
  end

  test "/pizza.json says open once the pizza menu has been emailed" do
    get "/pizza.json"
    assert_equal "opens_with_weekly_menu", JSON.parse(response.body)["menu"]["orderingStatus"]

    @menu.publish_to_subscribers!
    get "/pizza.json"
    menu_json = JSON.parse(response.body)["menu"]
    assert_equal "open", menu_json["orderingStatus"]
    refute menu_json["notOpenYet"]
  end

  # --- /admin ---

  test "ActiveAdmin: the pizza menu page has a send button in a week with no bread menu" do
    sign_in users(:kyle)
    get "/admin/menus/#{@menu.id}"
    assert_select "form#pizza-send[action='/admin/menus/#{@menu.id}/email_menu'] button[data-confirm=?]",
                  "Email this pizza menu to #{subscribers} subscribers?", text: "Email pizza menu to subscribers"
    assert_match "No bread menu this week", response.body

    assert_enqueued_with(job: SendWeeklyMenuJob, args: [ @menu.id ]) do
      post "/admin/menus/#{@menu.id}/email_menu"
    end
    assert_redirected_to "/admin/menus/#{@menu.id}"
    assert_equal "Menu 'Pizza Mazone' was emailed to #{subscribers} subscribers", flash[:notice]
    assert @menu.reload.emailed_at
    assert ActiveAdmin::Comment.where(resource: @menu).exists?(body: flash[:notice])
    assert ActivityEvent.exists?(action: "menu_published", week_id: "26w50")

    follow_redirect!
    assert_select ".status_tag", "Open for pre-orders"
    assert_match "Emailed to subscribers", response.body
  end

  test "ActiveAdmin: with a bread menu that week, no button and the send is refused" do
    bread = email_pizza_week_menu!(emailed_at: nil)
    sign_in users(:kyle)
    get "/admin/menus/#{@menu.id}"
    assert_select "form#pizza-send", 0
    assert_match "when this week's regular menu is emailed", response.body

    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      post "/admin/menus/#{@menu.id}/email_menu"
    end
    assert_redirected_to "/admin/menus/#{@menu.id}"
    assert_equal "Pizza goes out in #{bread.name}'s email. Send that menu instead.", flash[:alert]
  end

  # --- /admin/pizza ---

  test "/admin/pizza: an admin sends the pizza menu from the week card" do
    sign_in users(:kyle)
    get "/admin/pizza/weeks/#{@menu.id}"
    assert_select ".pk-stamp", "Draft"
    assert_match "No bread menu this week. Goes live when it's emailed to subscribers.", response.body
    assert_select "form#pizza-send[action='/admin/pizza/weeks/#{@menu.id}/send'] button", "Email pizza menu to subscribers"
    assert_select "form#pizza-send[onsubmit=?]", "return confirm('Email this pizza menu to #{subscribers} subscribers?')"

    assert_enqueued_with(job: SendWeeklyMenuJob, args: [ @menu.id ]) do
      post "/admin/pizza/weeks/#{@menu.id}/send"
    end
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}"
    assert_equal "Emailed to #{subscribers} subscribers. Pizza is live.", flash[:notice]
    assert ActivityEvent.exists?(action: "menu_published", user: users(:kyle))

    follow_redirect!
    assert_select ".pk-stamp", "Live"
    assert_select "#pizza-sent", /Emailed to subscribers Wed 12\/9 at 10:00am/
    assert_select "form#pizza-send", 0
  end

  test "/admin/pizza: a refused send comes back with the reason" do
    email_pizza_week_menu!(emailed_at: nil)
    sign_in users(:kyle)
    get "/admin/pizza/weeks/#{@menu.id}"
    assert_select "form#pizza-send", 0
    assert_match "Goes live on its own when Motzi sends this week's menu", response.body

    post "/admin/pizza/weeks/#{@menu.id}/send"
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}"
    assert_match "Pizza goes out in", flash[:alert]
    assert_nil @menu.reload.emailed_at
  end

  test "/admin/pizza: a pizza chef sees who sends it and can't send" do
    sign_in @chef
    get "/admin/pizza/weeks/#{@menu.id}"
    assert_select "form#pizza-send", 0
    assert_select "#pizza-send-note", "Motzi sends the pizza menu out."

    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      post "/admin/pizza/weeks/#{@menu.id}/send"
    end
    assert_response :forbidden
    assert_nil @menu.reload.emailed_at
  end

  test "/admin/pizza: sending needs the CSRF token" do
    forgery_was = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    sign_in users(:kyle)

    get "/admin/pizza/weeks/#{@menu.id}"
    assert_select "form#pizza-send input[name=authenticity_token]"

    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      post "/admin/pizza/weeks/#{@menu.id}/send"
    end
    assert_response :unprocessable_content
    assert_nil @menu.reload.emailed_at

    sign_in users(:kyle) # (Devise signs everyone out of a session that sends a bad token)
    get "/admin/pizza/weeks/#{@menu.id}"
    token = css_select("meta[name='csrf-token']").first["content"]
    post "/admin/pizza/weeks/#{@menu.id}/send", params: { authenticity_token: token }
    assert_response :see_other
    assert @menu.reload.emailed_at
  ensure
    ActionController::Base.allow_forgery_protection = forgery_was
  end
end
