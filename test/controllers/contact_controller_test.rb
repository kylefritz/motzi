require "test_helper"

class ContactControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  # Form tests run against the live site; gating (including POST) is covered
  # in MarketingGateTest.
  TURNSTILE_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"

  # Turnstile is off unless a test turns it on (the local .env may set it).
  setup do
    Setting.homepage = "marketing"
    @turnstile_env = ENV.slice("TURNSTILE_SECRET_KEY", "TURNSTILE_SITE_KEY", "CLOUDFLARE_AI_TOKEN")
    ENV.delete("TURNSTILE_SECRET_KEY")
    ENV.delete("TURNSTILE_SITE_KEY")
    ENV.delete("CLOUDFLARE_AI_TOKEN")
  end

  teardown do
    Setting.homepage = "menu"
    @turnstile_env.each { |key, value| ENV[key] = value }
  end

  def valid_params(**extra)
    { contact_message: { name: "Maya", email: "maya@example.com", message: "Hello!" } }.deep_merge(extra)
  end

  test "show renders for logged-out visitor" do
    get "/contact"
    assert_response :success
    assert_select "body.marketing"
  end

  test "show renders for logged-in user" do
    sign_in users(:kyle)
    get "/contact"
    assert_response :success
  end

  test "renders bakery address, phone, and hours" do
    get "/contact"
    assert_select "h1", text: /Contact Us/i
    assert_select "address", text: /2801 Guilford Ave/
    assert_match /443-272-1515/, @response.body
    assert_match /Tues\s*[-–]\s*Sat/i, @response.body
  end

  test "an edited address shows in the footer and the page description" do
    MarketingCopy.update!("contact_address" => "1 New St\nBaltimore, MD 21201")

    get "/contact"
    assert_select "footer.marketing-footer address", text: "1 New St Baltimore, MD 21201"
    assert_select "meta[name=description][content*=?]", "visit us at 1 New St, Baltimore, MD 21201."
    assert_no_match(/Guilford/, @response.body)
  end

  test "show renders the form" do
    get "/contact"
    assert_select "form[action=?][method=?]", "/contact", "post"
    assert_select "input[name='contact_message[name]']"
    assert_select "input[name='contact_message[email]']"
    assert_select "input[name='contact_message[phone]']"
    assert_select "textarea[name='contact_message[message]']"
  end

  test "create with valid params persists a ContactMessage and redirects" do
    assert_difference -> { ContactMessage.count }, 1 do
      post "/contact", params: { contact_message: {
        name: "Maya", email: "maya@example.com", phone: "410-555-1212", message: "Hello!"
      } }
    end
    assert_redirected_to "/contact"
    follow_redirect!
    assert_match /thanks/i, @response.body
  end

  test "create captures ip and user_agent" do
    post "/contact", params: { contact_message: {
      name: "X", email: "x@y.com", message: "hi"
    } }, headers: { "User-Agent" => "TestBot/1.0" }
    msg = ContactMessage.order(:created_at).last
    assert_equal "TestBot/1.0", msg.user_agent
    assert_not_nil msg.ip
  end

  test "create truncates an over-long user agent instead of rejecting" do
    assert_difference -> { ContactMessage.count }, 1 do
      post "/contact",
        params: { contact_message: { name: "X", email: "x@y.com", message: "hi" } },
        headers: { "User-Agent" => "U" * 600 }
    end
    assert_redirected_to "/contact"
  end

  test "create with invalid params re-renders show with 422" do
    assert_no_difference -> { ContactMessage.count } do
      post "/contact", params: { contact_message: { name: "", email: "", message: "" } }
    end
    assert_response :unprocessable_entity
    assert_select "form[action=?]", "/contact"
  end

  test "honeypot field silently swallows submission" do
    assert_no_difference -> { ContactMessage.count } do
      post "/contact", params: { contact_message: {
        name: "Spammer", email: "spam@bad.com", message: "buy stuff", website: "http://bad.example"
      } }
    end
    assert_redirected_to "/contact"  # bot thinks it succeeded
  end

  test "create queues the triage job, which emails the bakery" do
    assert_enqueued_with(job: ContactMessageTriageJob) do
      post "/contact", params: valid_params
    end

    assert_emails(1) { perform_enqueued_jobs }
    assert ContactMessage.order(:id).last.notified_at.present?
  end

  test "the form carries a signed start time, and Turnstile when it's configured" do
    get "/contact"
    assert_select "input[type=hidden][name=form_started]"
    assert_select ".cf-turnstile", count: 0

    with_env("TURNSTILE_SITE_KEY" => "site-key") { get "/contact" }
    assert_select ".contact-form .cf-turnstile[data-sitekey=?]", "site-key"
    assert_select "script[src^=?]", "https://challenges.cloudflare.com/turnstile/"
  end

  test "a message sent seconds after the page loaded is kept as spam and not emailed" do
    post "/contact", params: valid_params.merge(form_started: ContactMessage.form_started_token(1.second.ago))

    assert_redirected_to "/contact"
    msg = ContactMessage.order(:id).last
    assert msg.spam?
    assert_equal [ "too_fast" ], msg.spam_reasons
    assert_emails(0) { perform_enqueued_jobs }
  end

  test "a person who took their time is emailed" do
    post "/contact", params: valid_params.merge(form_started: ContactMessage.form_started_token(1.minute.ago))

    assert_not ContactMessage.order(:id).last.spam?
    assert_emails(1) { perform_enqueued_jobs }
  end

  test "a forged start time is ignored, not trusted" do
    post "/contact", params: valid_params.merge(form_started: Time.current.to_i.to_s)
    assert_not ContactMessage.order(:id).last.spam?
  end

  test "failing Turnstile keeps the message as spam, unemailed, and still thanks the sender" do
    stub_request(:post, TURNSTILE_URL).to_return(body: { success: false }.to_json)

    with_env("TURNSTILE_SECRET_KEY" => "secret") do
      assert_difference -> { ContactMessage.spam.count }, 1 do
        post "/contact", params: valid_params.merge("cf-turnstile-response": "bad")
      end
    end
    assert_redirected_to "/contact"
    follow_redirect!
    assert_match(/thanks/i, @response.body)
    assert_equal [ "turnstile" ], ContactMessage.order(:id).last.spam_reasons
    assert_emails(0) { perform_enqueued_jobs }
  end

  test "no Turnstile token from a post that never loaded the page counts as failing it" do
    with_env("TURNSTILE_SECRET_KEY" => "secret") do
      post "/contact", params: valid_params
    end
    assert_equal [ "turnstile" ], ContactMessage.order(:id).last.spam_reasons
  end

  # A real order from iPhone Safari on 12/19 came in with an empty token after
  # two minutes on the page, and was kept from the bakery as spam.
  test "no Turnstile token from a person who loaded the page and took their time still reaches the bakery" do
    with_env("TURNSTILE_SECRET_KEY" => "secret") do
      post "/contact", params: valid_params.merge("cf-turnstile-response": "",
                                                  form_started: ContactMessage.form_started_token(2.minutes.ago))
    end
    message = ContactMessage.order(:id).last
    assert_not message.spam?
    assert_empty message.spam_reasons
    assert_emails(1) { perform_enqueued_jobs }
    assert_not_requested :post, TURNSTILE_URL
  end

  test "no Turnstile token and sent seconds after loading is still spam" do
    with_env("TURNSTILE_SECRET_KEY" => "secret") do
      post "/contact", params: valid_params.merge("cf-turnstile-response": "",
                                                  form_started: ContactMessage.form_started_token(1.second.ago))
    end
    assert_equal [ "too_fast" ], ContactMessage.order(:id).last.spam_reasons
    assert_emails(0) { perform_enqueued_jobs }
  end

  test "a rejected Turnstile token is spam even from a page that was loaded" do
    stub_request(:post, TURNSTILE_URL).to_return(body: { success: false }.to_json)

    with_env("TURNSTILE_SECRET_KEY" => "secret") do
      post "/contact", params: valid_params.merge("cf-turnstile-response": "bad",
                                                  form_started: ContactMessage.form_started_token(2.minutes.ago))
    end
    assert_equal [ "turnstile" ], ContactMessage.order(:id).last.spam_reasons
  end

  test "passing Turnstile goes through to the bakery" do
    stub_request(:post, TURNSTILE_URL).to_return(body: { success: true }.to_json)

    with_env("TURNSTILE_SECRET_KEY" => "secret") do
      post "/contact", params: valid_params.merge("cf-turnstile-response": "good")
    end
    assert_not ContactMessage.order(:id).last.spam?
    assert_emails(1) { perform_enqueued_jobs }
  end

  test "a bot-shaped phone number is a form error, not a saved message" do
    assert_no_difference -> { ContactMessage.count } do
      post "/contact", params: valid_params(contact_message: { phone: "541137111" })
    end
    assert_response :unprocessable_entity
    assert_select ".form-errors li", text: /phone/i
  end

  test "honeypot does NOT enqueue email" do
    assert_enqueued_emails 0 do
      post "/contact", params: { contact_message: {
        name: "Bot", email: "bot@bad.com", message: "spam", website: "http://bad"
      } }
    end
  end
end
