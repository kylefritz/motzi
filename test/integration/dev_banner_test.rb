require "test_helper"
require "minitest/mock"

# The "Local dev — no real orders" banner and the "sent from local dev" email
# footer show in development only. Review apps (REVIEW_APP) are gone (#487),
# so no environment variable can turn them on in a deployed app.
class DevBannerTest < ActionDispatch::IntegrationTest
  DEVELOPMENT = ActiveSupport::EnvironmentInquirer.new("development")

  setup { menus(:week2).make_current! }

  test "no dev banner outside development, even with the old REVIEW_APP variable set" do
    with_review_app_env do
      get "/menu"
    end
    assert_response :success
    assert_no_match "dev-banner", response.body
    assert_no_match "Local dev", response.body
  end

  test "dev banner shows in development" do
    Rails.stub(:env, DEVELOPMENT) { get "/menu" }
    assert_response :success
    assert_match "dev-banner", response.body
    assert_match "Local dev — no real orders or charges!", response.body
  end

  test "menu email has no local-dev footer outside development, even with REVIEW_APP set" do
    email = with_review_app_env do
      MenuMailer.with(menu: menus(:week1), user: users(:kyle)).weekly_menu_email.tap(&:body)
    end
    assert_no_match "not production", email.html_part.body.to_s
    assert_no_match "not production", email.text_part.body.to_s
  end

  test "menu email says local dev in development" do
    email = Rails.stub(:env, DEVELOPMENT) do
      MenuMailer.with(menu: menus(:week1), user: users(:kyle)).weekly_menu_email.tap(&:body)
    end
    assert_match "sent from local dev", email.html_part.body.to_s
    assert_match "sent from local dev", email.text_part.body.to_s
  end

  private

  def with_review_app_env
    previous = ENV["REVIEW_APP"]
    ENV["REVIEW_APP"] = "true"
    yield
  ensure
    ENV["REVIEW_APP"] = previous
  end
end
