require "test_helper"
require "webmock/minitest"
require "minitest/mock"

class Api::FeedbacksControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  TURNSTILE_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"

  setup do
    @original_secret = ENV["TURNSTILE_SECRET_KEY"]
    ENV["TURNSTILE_SECRET_KEY"] = "test-secret"
  end

  teardown do
    ENV["TURNSTILE_SECRET_KEY"] = @original_secret
  end

  test "creates feedback and sends email" do
    stub_turnstile(success: true)

    assert_difference "Feedback.count", 1 do
      assert_emails 1 do
        post api_feedbacks_path, params: {
          feedback: {
            source: "404",
            message: "Can't find sourdough",
            email: "customer@example.com",
            url: "/sourdough"
          },
          turnstile_token: "valid-token"
        }, as: :json
      end
    end

    assert_response :created
    feedback = Feedback.last
    assert_equal "404", feedback.source
    assert_equal "Can't find sourdough", feedback.message
    assert_equal "customer@example.com", feedback.email
    assert_equal "/sourdough", feedback.url
  end

  test "returns 422 with invalid params" do
    stub_turnstile(success: true)

    assert_no_difference "Feedback.count" do
      post api_feedbacks_path, params: {
        feedback: { source: "404", message: "" },
        turnstile_token: "valid-token"
      }, as: :json
    end

    assert_response :unprocessable_entity
  end

  test "returns 403 with invalid turnstile token" do
    stub_turnstile(success: false)

    assert_no_difference "Feedback.count" do
      post api_feedbacks_path, params: {
        feedback: { source: "404", message: "test" },
        turnstile_token: "invalid"
      }, as: :json
    end

    assert_response :forbidden
  end

  test "skips turnstile for 500 page without token" do
    assert_difference "Feedback.count", 1 do
      post api_feedbacks_path, params: {
        feedback: {
          source: "500",
          message: "Everything broke"
        }
      }, as: :json
    end

    assert_response :created
  end

  test "skips turnstile for menu source when user is authenticated" do
    user = users(:ljf)
    sign_in user

    assert_difference "Feedback.count", 1 do
      post api_feedbacks_path, params: {
        feedback: { source: "menu", message: "Love the challah" }
      }, as: :json
    end

    assert_response :created
  end

  # The menu page's "Share feedback" form has no Turnstile widget and posts no
  # uid, and the menu is open to guests and to members who arrive by uid link
  # (no session). It is rate limited instead (rack_attack.rb).
  test "accepts menu feedback from a guest or uid-link member, who has no session" do
    assert_difference "Feedback.count", 1 do
      assert_emails 1 do
        post api_feedbacks_path, params: {
          feedback: { source: "menu", message: "Love the challah", url: "http://www.example.com/menu?uid=abcd" }
        }, as: :json
      end
    end

    assert_response :created
  end

  test "requires turnstile for general source when not authenticated" do
    assert_no_difference "Feedback.count" do
      post api_feedbacks_path, params: {
        feedback: { source: "general", message: "Spam" }
      }, as: :json
    end

    assert_response :forbidden
  end

  test "requires turnstile for 404 source without token" do
    assert_no_difference "Feedback.count" do
      post api_feedbacks_path, params: {
        feedback: { source: "404", message: "Missing page" }
      }, as: :json
    end

    assert_response :forbidden
  end

  test "handles turnstile network failure gracefully" do
    stub_request(:post, TURNSTILE_URL).to_raise(SocketError.new("getaddrinfo: Name or service not known"))

    assert_difference "Feedback.count", 1 do
      post api_feedbacks_path, params: {
        feedback: { source: "404", message: "Page missing" },
        turnstile_token: "some-token"
      }, as: :json
    end

    assert_response :created
  end

  test "a Turnstile timeout lets the feedback through, as before" do
    stub_request(:post, TURNSTILE_URL).to_timeout

    assert_difference "Feedback.count", 1 do
      post api_feedbacks_path, params: {
        feedback: { source: "404", message: "Page missing" },
        turnstile_token: "some-token"
      }, as: :json
    end
    assert_response :created
  end

  test "the Turnstile check gives up after a few seconds, not Net::HTTP's 60" do
    stub_turnstile(success: true)
    opened = []
    real_start = Net::HTTP.method(:start)
    spy = ->(*args, **opts, &block) { opened << opts; real_start.call(*args, **opts, &block) }

    Net::HTTP.stub(:start, spy) do
      post api_feedbacks_path, params: { feedback: { source: "404", message: "hi" }, turnstile_token: "t" }, as: :json
    end

    assert_response :created
    assert_equal 1, opened.size
    assert_equal 3, opened.first[:open_timeout]
    assert_equal 5, opened.first[:read_timeout]
  end

  test "captures user agent" do
    stub_turnstile(success: true)

    post api_feedbacks_path,
      params: {
        feedback: { source: "404", message: "test" },
        turnstile_token: "valid-token"
      },
      headers: { "User-Agent" => "TestBrowser/1.0" },
      as: :json

    assert_response :created
    assert_equal "TestBrowser/1.0", Feedback.last.user_agent
  end

  private

  def stub_turnstile(success:)
    stub_request(:post, TURNSTILE_URL)
      .to_return(body: { success: success }.to_json, headers: { "Content-Type" => "application/json" })
  end
end
