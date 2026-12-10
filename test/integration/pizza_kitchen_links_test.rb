require "test_helper"

# A pizza chef (Ezra) finds his kitchen: a "Pizza kitchen" link where admins
# see "Admin", and /admin sends him to /admin/pizza instead of the home page.
class PizzaKitchenLinksTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    @chef = User.create!(first_name: "Ezra", last_name: "Chef", email: "ezra.chef@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  test "/admin sends a pizza chef to his kitchen" do
    sign_in @chef
    get "/admin"
    assert_redirected_to "/admin/pizza"

    get "/admin/menus"
    assert_redirected_to "/admin/pizza"
  end

  test "/admin still sends a member home" do
    sign_in users(:ljf)
    get "/admin"
    assert_redirected_to "/"
    assert_equal "you must be an admin", flash[:alert]
  end

  test "a pizza chef sees a Pizza kitchen link on the menu and the marketing site" do
    sign_in @chef
    get "/menu"
    assert_select "footer a[href='/admin/pizza']", "Pizza kitchen"
    assert_select "a[href='/admin']", 0

    Setting.homepage = "marketing"
    get "/about"
    assert_select ".marketing-nav a[href='/admin/pizza']", "Pizza kitchen"
    assert_select ".marketing-nav a[href='/admin']", 0
  ensure
    Setting.homepage = "menu"
  end

  test "an admin sees the Admin link, not the kitchen link" do
    sign_in users(:russell)
    get "/menu"
    assert_select "footer a[href='/admin']", "Admin Site"
    assert_select "footer a[href='/admin/pizza']", 0
  end

  test "a member sees neither" do
    sign_in users(:ljf)
    get "/menu"
    assert_select "a[href='/admin']", 0
    assert_select "a[href='/admin/pizza']", 0
  end
end
