require "test_helper"
require "minitest/mock"

# Reproduces the 2026-07-14 incident: a binary-encoded (ASCII-8BIT) setting
# rendered into a UTF-8 template 500'd the page, and the error tracker
# recorded nothing — serializing the reporter context (which contains the
# live controller instance) to jsonb recursed until SystemStackError.
# The note is sanitized (and so re-encoded as UTF-8) now, so the test raises
# the same error from the note directly.
class ErrorTrackingCaptureTest < ActionDispatch::IntegrationTest
  test "unhandled controller exception is recorded with url and request data" do
    env_config = Rails.application.env_config
    original = env_config["action_dispatch.show_exceptions"]
    env_config["action_dispatch.show_exceptions"] = :all

    broken_note = -> { raise Encoding::CompatibilityError, "incompatible character encodings: UTF-8 and BINARY (ASCII-8BIT)" }
    assert_difference -> { ErrorEvent.count }, +1 do
      Setting.stub(:signup_form_note_html, broken_note) { get "/users/sign_up" }
    end

    assert_response :internal_server_error
    event = ErrorEvent.last
    assert_match(/incompatible character encodings/, event.message)
    assert_equal "/users/sign_up", event.url
    assert_equal "server", event.source
    assert_equal false, event.context["handled"]
  ensure
    env_config["action_dispatch.show_exceptions"] = original
  end
end
