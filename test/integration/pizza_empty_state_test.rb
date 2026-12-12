require "test_helper"

# Before the first real pizza week there are no preorder menus at all (Dec 2026:
# the test weeks were deleted in production). Every page a chef, an admin, a
# member or a guest can reach must still load.
class PizzaEmptyStateTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    preorders = Menu.where(menu_type: "preorder")
    orders = Order.where(menu_id: preorders.select(:id))
    OrderItem.where(order_id: orders.select(:id)).delete_all
    orders.delete_all
    preorders.each(&:destroy!)
    assert_equal 0, Menu.where(menu_type: "preorder").count

    Setting.menu_id = menus(:week1).id
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  KITCHEN = [ "/admin/pizza", "/admin/pizza/weeks/new", "/admin/pizza/tonight", "/admin/pizza/prep",
              "/admin/pizza/labels", "/admin/pizza/accounting", "/admin/pizza/whats_new" ].freeze

  test "every kitchen page loads with no pizza weeks, for a chef and an admin" do
    [ @chef, users(:kyle) ].each do |user|
      sign_in user
      KITCHEN.each do |path|
        get path
        follow_redirect! while response.redirect? # no week yet: on to "Start a week"
        assert_response :success, "#{user.email} on #{path}"
      end
      sign_out user
    end
  end

  test "the kitchen sends you to start a week when there is none" do
    sign_in @chef
    get "/admin/pizza"
    assert_redirected_to "/admin/pizza/weeks/new"
  end

  test "Orders, Labels and Accounting send you to start a week, with a nudge, not an error" do
    sign_in @chef
    [ "/admin/pizza/tonight", "/admin/pizza/labels", "/admin/pizza/accounting" ].each do |path|
      get path
      assert_redirected_to "/admin/pizza/weeks/new", path
      assert_nil flash[:alert], path
      assert_match "No pizza weeks yet. Start one here", flash[:notice], path
    end
    follow_redirect!
    assert_select "p", text: /add a night with its pickup times/
    assert_select "p", text: /copy last week/, count: 0
  end

  test "the admin dashboard loads with no pizza weeks" do
    sign_in users(:kyle)
    get "/admin"
    assert_response :success
  end

  test "the menu and the Pizza tab load with no pizza weeks, signed in or not" do
    [ users(:ljf), nil ].each do |user|
      sign_in user if user
      [ "/menu", "/menu.json", "/pizza.json", "/pizza" ].each do |path|
        get path
        assert_includes [ 200, 302, 404 ], response.status, "#{user&.email || 'guest'} on #{path}"
        assert_not_equal 500, response.status
      end
      sign_out user if user
    end
  end
end
