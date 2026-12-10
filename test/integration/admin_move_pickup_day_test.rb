require "test_helper"

# Staff move a bread order to another pickup day on its menu when a member's
# schedule changes (Russell asked, 2026-12-10). Pizza has its own move with
# pickup times (pizza kitchen, #538).
class AdminMovePickupDayTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @order = orders(:kyle_week1)
    @thurs = pickup_days(:w1_d1_thurs)
    @sat = pickup_days(:w1_d2_sat)
  end

  test "moves every item on one day to another and keeps pay it forward put" do
    @order.order_items.create!(item: items(:pay_it_forward), pickup_day: @thurs)

    unusual = @order.move_pickup_day!(from: @thurs, to: @sat)

    assert_equal [], unusual
    bread = @order.order_items.reject(&:pay_it_forward?)
    assert_equal [ @sat.id ], bread.map(&:pickup_day_id).uniq
    assert_equal @thurs.id, @order.order_items.find(&:pay_it_forward?).pickup_day_id
  end

  test "names items the menu doesn't offer on the new day, and moves them anyway" do
    menu_item_pickup_days(:w1_pumpkin_sat).destroy!

    unusual = @order.move_pickup_day!(from: @thurs, to: @sat)

    assert_equal [ "Pumpkin" ], unusual
    assert_equal @sat.id, order_items(:k_w1_pumpkin_day1).reload.pickup_day_id
  end

  test "refuses a day from another menu, an empty day and pizza orders" do
    assert_raises(ArgumentError) { @order.move_pickup_day!(from: @thurs, to: pickup_days(:w2_d1_thurs)) }
    assert_raises(ArgumentError) { @order.move_pickup_day!(from: @sat, to: @thurs) }

    pizza = menus(:pizza_night).orders.create!(user: users(:kyle))
    assert_raises(ArgumentError) { pizza.move_pickup_day!(from: pickup_days(:pizza_thu), to: pickup_days(:pizza_thu)) }
  end

  test "admin order page offers the move and it emails the member the new day" do
    sign_in users(:kyle)

    get admin_order_path(@order)
    assert_response :success
    assert_select "form.ap-move-pickup-day select[name=to] option", text: /Saturday/

    assert_enqueued_emails 1 do
      patch move_pickup_day_admin_order_path(@order), params: { from: @thurs.id, to: @sat.id, email: "1" }
    end
    assert_redirected_to admin_order_path(@order)
    follow_redirect!
    assert_match "Moved to Saturday", response.body
    assert_equal @sat.id, order_items(:k_w1_pumpkin_day1).reload.pickup_day_id
  end

  test "admin move without the email box sends nothing" do
    sign_in users(:kyle)

    assert_no_enqueued_emails do
      patch move_pickup_day_admin_order_path(@order), params: { from: @thurs.id, to: @sat.id }
    end
    assert_equal @sat.id, order_items(:k_w1_pumpkin_day1).reload.pickup_day_id
  end

  test "admin move to the same day changes nothing" do
    sign_in users(:kyle)

    patch move_pickup_day_admin_order_path(@order), params: { from: @thurs.id, to: @thurs.id }

    follow_redirect!
    assert_match "already", response.body
  end
end
