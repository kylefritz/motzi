require "test_helper"

class Admin::OrdersControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/orders"
    assert_response :success
  end

  test "get show" do
    obj = Menu.current.orders.first
    get "/admin/orders/#{obj.id}"
    assert_response :success
  end

  test "get edit" do
    obj = Menu.current.orders.first
    get "/admin/orders/#{obj.id}/edit"
    assert_response :success
  end

  test "order form: member picker, menus newest first, no Ahoy visit" do
    order = orders(:ljf_week1)
    get "/admin/orders/#{order.id}/edit"
    assert_response :success

    assert_select "select[name='order[user_id]']", 0
    assert_select "div[data-user-picker][data-name='order[user_id]'][data-user-id='#{users(:ljf).id}']"
    assert_select "[name='order[ahoy_visit_id]']", 0

    week_ids = css_select("select[name='order[menu_id]'] option").map(&:text).reject(&:blank?).map { |t| t.split(" · ").first }
    assert_equal week_ids.sort.reverse, week_ids
    assert_select "select[name='order[menu_id]'] option[selected][value='#{order.menu_id}']"
  end

  test "update saves member, menu and comments" do
    order = orders(:ljf_week1)
    patch "/admin/orders/#{order.id}", params: { order: { user_id: users(:jess).id, menu_id: menus(:week2).id, comments: "moved" } }
    assert_redirected_to "/admin/orders/#{order.id}"

    order.reload
    assert_equal users(:jess), order.user
    assert_equal menus(:week2), order.menu
    assert_equal "moved", order.comments
  end

  test "delete order" do
    order = Menu.current.orders.first
    assert_difference "Order.count", -1 do
      delete "/admin/orders/#{order.id}"
    end
    assert_redirected_to "/admin/orders"
  end

  test "item_list view" do
    def render(order_items)
      OrdersController.render(partial: "admin/orders/order_items", locals: { order_items: order_items })
    end

    thu, sat = menus(:week1).pickup_days

    assert_match /no items/i, render([])

    orders(:ljf_week1).tap do |o|
      render(o.order_items).tap do |html|
        refute_match /thu/i, html
        assert_match /sat/i, html
        assert_match /classic/i, html
      end

      o.order_items.create!(item: items(:classic), quantity: 1, pickup_day: thu)
      o.order_items.create!(item: items(:pumpkin), quantity: 5, pickup_day: thu)
      o.order_items.create!(item: items(:pumpkin), quantity: 1, pickup_day: thu)

      render(o.order_items).tap do |html|
        assert_match /thu/i, html
        assert_match /sat/i, html
        assert_match /classic/i, html
        assert_match /6x/i, html
        assert_match /pumpkin/i, html
      end

      o.order_items.create!(item: items(:pay_it_forward), quantity: 2, pickup_day: thu)

      render(o.order_items).tap do |html|
        assert_match /2x/i, html
        assert_match /pay it forward/i, html
      end
    end
  end
end
