require "test_helper"

class Admin::OrderItemsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/order_items"
    assert_response :success
  end

  test "get show" do
    obj = Menu.current.orders.first.order_items.first
    get "/admin/order_items/#{obj.id}"
    assert_response :success
  end

  # The generated new/edit forms listed every order (~28k) in a dropdown.
  test "no new or edit pages" do
    obj = Menu.current.orders.first.order_items.first

    assert_no_route :get, "/admin/order_items/#{obj.id}/edit"
    assert_no_route :patch, "/admin/order_items/#{obj.id}"
    get "/admin/order_items/new"
    assert_response :not_found, "new is read as a show of id \"new\""
  end
end
