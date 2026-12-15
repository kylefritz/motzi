require "test_helper"

class Admin::OrderItemsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get show" do
    obj = Menu.current.orders.first.order_items.first
    get "/admin/order_items/#{obj.id}"
    assert_response :success
    assert_select ".breadcrumb a[href=?]", "/admin/orders/#{obj.order_id}"
  end

  # Order lines change only through Order#update_items! (the order pages).
  # The generated new/edit forms listed every order (~28k) in a dropdown, and
  # nothing linked to the index (~780 queries on production data).
  test "only the show page is left" do
    obj = Menu.current.orders.first.order_items.first

    assert_no_route :get, "/admin/order_items"
    assert_no_route :get, "/admin/order_items/#{obj.id}/edit"
    assert_no_route :patch, "/admin/order_items/#{obj.id}"
    assert_no_route :delete, "/admin/order_items/#{obj.id}"
    assert_no_route :post, "/admin/order_items/batch_action"
    get "/admin/order_items/new"
    assert_response :not_found, "new is read as a show of id \"new\""
  end
end
