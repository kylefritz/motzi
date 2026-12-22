require "test_helper"
require "webmock/minitest"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  TURNSTILE_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"

  setup do
    @original_secret = ENV["TURNSTILE_SECRET_KEY"]
  end

  teardown do
    ENV["TURNSTILE_SECRET_KEY"] = @original_secret
  end

  test "a member can't delete their own account, and their orders stay" do
    member = users(:kyle)
    sign_in member

    assert_no_difference [ "User.count", "Order.count", "CreditItem.count" ] do
      delete user_registration_path
    end

    assert_redirected_to edit_user_registration_path
    assert_match Setting.shop.email_reply_to, flash[:alert]

    get edit_user_registration_path
    assert_select "form[action='#{user_registration_path}'] input[name='_method'][value='delete']", 0
  end

  test "signup succeeds when turnstile key is not configured" do
    ENV["TURNSTILE_SECRET_KEY"] = nil

    assert_difference "User.count", 1 do
      post user_registration_path, params: {
        user: { name: "New Baker", email: "new@example.com", password: "password123" }
      }
    end
  end

  test "signup succeeds with valid turnstile token" do
    ENV["TURNSTILE_SECRET_KEY"] = "test-secret"
    stub_turnstile(success: true)

    assert_difference "User.count", 1 do
      post user_registration_path, params: {
        user: { name: "New Baker", email: "valid@example.com", password: "password123" },
        "cf-turnstile-response": "valid-token"
      }
    end
  end

  test "signup rejected with invalid turnstile token" do
    ENV["TURNSTILE_SECRET_KEY"] = "test-secret"
    stub_turnstile(success: false)

    assert_no_difference "User.count" do
      post user_registration_path, params: {
        user: { name: "Bot", email: "bot@example.com", password: "password123" },
        "cf-turnstile-response": "invalid-token"
      }
    end

    assert_redirected_to new_user_registration_path
  end

  test "signup rejected when turnstile token is missing" do
    ENV["TURNSTILE_SECRET_KEY"] = "test-secret"

    assert_no_difference "User.count" do
      post user_registration_path, params: {
        user: { name: "Bot", email: "bot@example.com", password: "password123" }
      }
    end

    assert_redirected_to new_user_registration_path
  end

  # error_events #4205, #4216: the widget didn't allow motzibread.com, so every
  # sign-up came without a token and was turned away, for 11 days, silently.
  test "a rejected signup is reported, without the person's details" do
    ENV["TURNSTILE_SECRET_KEY"] = "test-secret"

    assert_difference -> { ErrorEvent.where(error_class: "RegistrationsController::RejectedByTurnstile").count }, 1 do
      post user_registration_path, params: {
        user: { first_name: "Marguerite", last_name: "Oatmeal", phone: "410-555-0199", email: "marguerite@example.com", password: "password123" }
      }
    end

    event = ErrorEvent.order(:id).last
    assert_equal "Sign-up rejected: no Turnstile token", event.message
    assert_no_match(/marguerite|oatmeal|555-0199|password123/i, event.request_data.to_json)
  end

  test "signup succeeds when turnstile API is unreachable" do
    ENV["TURNSTILE_SECRET_KEY"] = "test-secret"
    stub_request(:post, TURNSTILE_URL).to_raise(SocketError.new("getaddrinfo: Name or service not known"))

    assert_difference "User.count", 1 do
      post user_registration_path, params: {
        user: { name: "Legit User", email: "legit@example.com", password: "password123" },
        "cf-turnstile-response": "some-token"
      }
    end
  end

  private

  def stub_turnstile(success:)
    stub_request(:post, TURNSTILE_URL)
      .to_return(body: { success: success }.to_json, headers: { "Content-Type" => "application/json" })
  end
end
