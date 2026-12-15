require "test_helper"

class Admin::VisitsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/visits"
    assert_response :success
  end

  test "the users of a page of visits load in one query" do
    users = User.limit(5).to_a
    users.each_with_index do |user, i|
      Ahoy::Visit.create!(visit_token: "t#{i}", visitor_token: "v#{i}", user: user, started_at: i.minutes.ago)
    end

    user_loads = 0
    counter = ->(*, payload) { user_loads += 1 if payload[:name] == "User Load" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
      get "/admin/visits", params: { scope: "with_user" }
    end
    assert_response :success
    users.each { |user| assert_select "a[href=?]", "/admin/users/#{user.id}", text: user.name }
    # the signed-in admin plus one preload, not one per row
    assert_operator user_loads, :<=, 2
  end
end
