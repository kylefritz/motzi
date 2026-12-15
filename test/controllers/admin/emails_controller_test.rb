require "test_helper"

class Admin::EmailsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  # The generated new form listed every order (~28k) in a dropdown.
  test "no new page" do
    get "/admin/emails/new"
    assert_response :not_found
  end
end
