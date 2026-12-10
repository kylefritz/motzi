require "test_helper"

# Staff edit a bread order's items in place on its admin page: move one line
# to another pickup day (a member's schedule changed; Russell asked,
# 2026-12-10), and on credit orders change a quantity or remove a line.
# Pizza has its own move with pickup times (pizza kitchen, #538).
class AdminOrderItemsEditorTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @order = orders(:kyle_week1)
    @thurs = pickup_days(:w1_d1_thurs)
    @sat = pickup_days(:w1_d2_sat)
    @pumpkin = order_items(:k_w1_pumpkin_day1)
    @classic = @order.order_items.create!(item: items(:classic), pickup_day: @thurs)
  end

  # Order#update_items!

  test "moves just one line to another day" do
    result = @order.update_items!(@pumpkin.id => { pickup_day_id: @sat.id })

    assert_equal [ [ "Pumpkin", @sat ] ], result.moved
    assert_equal [], result.unusual
    assert result.moved_day?
    assert_equal @sat.id, @pumpkin.reload.pickup_day_id
    assert_equal @thurs.id, @classic.reload.pickup_day_id
  end

  test "names items the menu doesn't offer on the new day, and moves them anyway" do
    menu_item_pickup_days(:w1_pumpkin_sat).destroy!

    result = @order.update_items!(@pumpkin.id.to_s => { "pickup_day_id" => @sat.id.to_s })

    assert_equal [ "Pumpkin" ], result.unusual
    assert_equal @sat.id, @pumpkin.reload.pickup_day_id
    assert_match "Heads up: Pumpkin isn't usually on the menu that day.", result.summary
  end

  test "changes a quantity and removes a line on a credit order" do
    result = @order.update_items!(@pumpkin.id => { quantity: "3" }, @classic.id => { quantity: 0 })

    assert_equal 3, @pumpkin.reload.quantity
    assert_not OrderItem.exists?(@classic.id)
    assert_equal [ [ "Pumpkin", 3 ] ], result.quantities
    assert_equal [ "Classic" ], result.removed
    assert_not result.moved_day?
    assert_equal "Changed Pumpkin to 3. Removed Classic.", result.summary
  end

  test "a card-paid order can move a day but not change quantities" do
    @order.update_columns(stripe_charge_amount: 12)

    error = assert_raises(ArgumentError) { @order.update_items!(@pumpkin.id => { quantity: 2, pickup_day_id: @sat.id }) }
    assert_match "paid by card", error.message
    assert_equal @thurs.id, @pumpkin.reload.pickup_day_id, "nothing saves when any line is refused"
    assert_raises(ArgumentError) { @order.update_items!(@classic.id => { quantity: 0 }) }

    @order.update_items!(@pumpkin.id => { quantity: 1, pickup_day_id: @sat.id })
    assert_equal @sat.id, @pumpkin.reload.pickup_day_id
  end

  test "refuses a day from another menu, a line from another order, bad quantities, emptying it and pizza" do
    assert_raises(ArgumentError) { @order.update_items!(@pumpkin.id => { pickup_day_id: pickup_days(:w2_d1_thurs).id }) }
    other = orders(:adrian_week1).order_items.first || orders(:adrian_week1).order_items.create!(item: items(:classic), pickup_day: @thurs)
    assert_raises(ArgumentError) { @order.update_items!(other.id => { pickup_day_id: @sat.id }) }
    assert_raises(ArgumentError) { @order.update_items!(@pumpkin.id => { quantity: "two" }) }
    assert_raises(ArgumentError) { @order.update_items!(@pumpkin.id => { quantity: -1 }) }
    assert_raises(ArgumentError) { @order.update_items!(@pumpkin.id => { quantity: 0 }, @classic.id => { quantity: 0 }) }
    assert_equal @thurs.id, @pumpkin.reload.pickup_day_id

    pizza = menus(:pizza_night).orders.create!(user: users(:kyle))
    assert_raises(ArgumentError) { pizza.update_items!({}) }
  end

  test "pay it forward keeps its day" do
    pif = @order.order_items.create!(item: items(:pay_it_forward), pickup_day: @thurs)

    result = @order.update_items!(pif.id => { pickup_day_id: @sat.id })

    assert_not result.any?
    assert_equal @thurs.id, pif.reload.pickup_day_id
  end

  # The admin page

  test "the order page edits its items in place and emails the new day" do
    sign_in users(:kyle)

    get admin_order_path(@order)
    assert_response :success
    assert_select "form.am-order-items[data-order-items-editor]" do
      assert_select "input[name=authenticity_token]"
      assert_select "select[name='items[#{@pumpkin.id}][pickup_day_id]'] option[selected]", text: /Thursday/
      assert_select "select[name='items[#{@pumpkin.id}][pickup_day_id]'] option", text: /Saturday/
      assert_select "input[name='items[#{@classic.id}][quantity]']"
      assert_select "input[name='items[#{@classic.id}][remove]']"
    end
    assert_select "[data-whats-new=order-items-editor]"

    assert_enqueued_emails 1 do
      patch update_items_admin_order_path(@order), params: {
        email: "1",
        items: { @pumpkin.id => { pickup_day_id: @sat.id, quantity: 1 }, @classic.id => { pickup_day_id: @thurs.id, quantity: 1 } }
      }
    end
    assert_redirected_to admin_order_path(@order)
    follow_redirect!
    assert_match "Moved Pumpkin to Saturday", response.body
    assert_match "We emailed", response.body
    assert_equal @sat.id, @pumpkin.reload.pickup_day_id
    assert_equal @thurs.id, @classic.reload.pickup_day_id
  end

  test "a day not usually baked is marked in the select" do
    menu_item_pickup_days(:w1_pumpkin_sat).destroy!
    sign_in users(:kyle)

    get admin_order_path(@order)
    assert_select "select[name='items[#{@pumpkin.id}][pickup_day_id]'] option", text: /Saturday.*\(not usually baked\)/
  end

  test "quantity changes and removals don't email, even with the box checked" do
    sign_in users(:kyle)

    assert_no_enqueued_emails do
      patch update_items_admin_order_path(@order), params: {
        email: "1",
        items: { @pumpkin.id => { pickup_day_id: @thurs.id, quantity: 2 }, @classic.id => { pickup_day_id: @thurs.id, quantity: 1, remove: "1" } }
      }
    end
    follow_redirect!
    assert_match "Changed Pumpkin to 2. Removed Classic.", response.body
    assert_not OrderItem.exists?(@classic.id)
  end

  test "a move without the email box sends nothing" do
    sign_in users(:kyle)

    assert_no_enqueued_emails do
      patch update_items_admin_order_path(@order), params: { items: { @pumpkin.id => { pickup_day_id: @sat.id } } }
    end
    assert_equal @sat.id, @pumpkin.reload.pickup_day_id
  end

  test "saving with nothing changed says so, and a refused change says why" do
    sign_in users(:kyle)

    patch update_items_admin_order_path(@order), params: { email: "1", items: { @pumpkin.id => { pickup_day_id: @thurs.id, quantity: 1 } } }
    follow_redirect!
    assert_match "Nothing changed", response.body

    patch update_items_admin_order_path(@order), params: { items: { @pumpkin.id => { pickup_day_id: pickup_days(:w2_d1_thurs).id } } }
    follow_redirect!
    assert_match "Pick a day on this order", response.body
  end

  test "a card-paid order shows quantities read-only with a note" do
    @order.update_columns(stripe_charge_amount: 12)
    sign_in users(:kyle)

    get admin_order_path(@order)
    assert_select "form.am-order-items" do
      assert_select "input[name$='[quantity]']", count: 0
      assert_select "input[name$='[remove]']", count: 0
      assert_select "select[name='items[#{@pumpkin.id}][pickup_day_id]']"
      assert_select ".ap-note", text: /refund/
    end
  end

  test "pizza orders keep the plain list" do
    pizza = menus(:pizza_night).orders.create!(user: users(:kyle))
    pizza.order_items.create!(item: items(:classic), pickup_day: pickup_days(:pizza_thu))
    sign_in users(:kyle)

    get admin_order_path(pizza)
    assert_response :success
    assert_select "form.am-order-items", count: 0
  end
end
