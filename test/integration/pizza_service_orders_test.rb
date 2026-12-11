require "test_helper"

# Ordering during service (Ezra's ask): after a pizza night's deadline, with
# the menu's switch on, members may still book a time at least the cutoff
# away, never one that has started. An order placed then may be changed or
# cancelled for the grace period, and shows as NEW in the kitchen until
# someone taps it. With the switch off, the deadline closes the night as it
# always has.
class PizzaServiceOrdersTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu) # Thu 12/10: deadline 4pm, pickup 6:00–8:30, 10-minute times of 2
    email_pizza_week_menu!
    menus(:week2).make_current!
    stub_payment_intent_create
    Setting.preorders_public = true
    Setting.pizza_credits = true
    @jess = users(:jess)
    @jess.update!(phone: "410-555-0199")
    CreditItem.create!(user: @jess, quantity: 40, memo: "test")
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  def teardown
    Setting.preorders_public = false
    Setting.pizza_credits = false
    travel_back
  end

  def at(time)
    Time.zone.parse("2026-12-10 #{time}")
  end

  def pizza(item = :plain_red, quantity: 1)
    { item_id: items(item).id, quantity: quantity, pickup_day_id: @day.id, modifier_ids: [] }
  end

  def book!(slot, cart: [ pizza ])
    post "/orders.json", params: { menu_id: @menu.id, cart: cart, pickup_slot_at: at(slot).iso8601, pay_with: "credits" }, as: :json
  end

  def edit(order, slot, cart: [ pizza ])
    put "/orders/#{order.id}.json", params: { cart: cart, pickup_slot_at: at(slot).iso8601 }, as: :json
  end

  def error_message
    JSON.parse(response.body)["message"]
  end

  def service_on!(**settings)
    @menu.update!(service_orders: true, **settings)
  end

  # --- the switch ---

  test "switch off: after the deadline the night is closed, as always" do
    travel_to at("18:30")
    sign_in @jess
    book! "19:00"
    assert_response :unprocessable_content
    assert_equal "ordering for this menu is closed", error_message

    get "/pizza.json"
    data = JSON.parse(response.body)
    assert_equal "closed", data["menu"]["orderingStatus"]
    assert_not data["menu"]["inService"]
  end

  test "switch on: after the deadline a member books a later time, which opens a grace period" do
    service_on!
    travel_to at("18:30")
    sign_in @jess
    assert_difference -> { @menu.orders.count } do
      book! "19:00"
    end
    assert_response :success
    validate_json_schema :preorder, response.body

    order = @menu.orders.last
    assert_equal at("18:32"), order.service_edit_until, "placed + 2 minutes, the default"
    assert order.kitchen_new?
    placed = JSON.parse(response.body)["placedOrder"]
    assert_equal at("18:32"), Time.zone.parse(placed["editableUntil"])
  end

  test "before the deadline nothing changes, switch on or off" do
    service_on!
    travel_to at("15:00")
    sign_in @jess
    book! "18:00"
    assert_response :success
    order = @menu.orders.last
    assert_nil order.service_edit_until
    assert_not order.kitchen_new?

    get "/pizza.json"
    data = JSON.parse(response.body)
    assert_not data["menu"]["inService"]
    assert_nil data["myOrders"].sole["editableUntil"]
  end

  test "after pickup ends nothing can be booked, switch on or not" do
    service_on!
    travel_to at("20:31")
    sign_in @jess
    book! "20:20"
    assert_response :unprocessable_content
  end

  # --- the cutoff and past times ---

  test "a time that has started can't be booked" do
    service_on!(service_cutoff_minutes: 0)
    travel_to at("18:30")
    sign_in @jess

    book! "18:20"
    assert_response :unprocessable_content
    assert_equal "6:20pm has already started. Please pick a later time", error_message

    book! "18:30"
    assert_response :unprocessable_content, "starting right now counts as started"

    book! "18:40"
    assert_response :success, "with no cutoff, the next time is fine"
  end

  test "the cutoff: a time takes orders until that many minutes before it" do
    service_on!(service_cutoff_minutes: 5)
    travel_to at("18:35")
    sign_in @jess
    book! "18:40"
    assert_response :success, "exactly 5 minutes out"

    travel_to at("18:36")
    book! "18:40"
    assert_response :unprocessable_content
    assert_equal "6:40pm is too soon: during pickup, orders close 5 minutes before each time. Please pick a later time",
                 error_message
  end

  test "the menu's data says which times are still open" do
    service_on!(service_cutoff_minutes: 15)
    travel_to at("18:30")
    get "/pizza.json"
    assert_response :success
    validate_json_schema :preorder, response.body
    data = JSON.parse(response.body)
    assert data["menu"]["inService"]
    assert_equal "open", data["menu"]["orderingStatus"]
    assert_equal "Orders placed during pickup hours may need an extra 5-10 minutes. Thanks!", data["menu"]["serviceNote"]
    assert_equal 15, data["menu"]["serviceCutoffMinutes"]

    day = data["pickupDays"].sole
    assert day["inService"]
    assert_not day["orderingClosed"]
    bookable = day["slots"].select { |s| s["bookable"] }.map { |s| Time.zone.parse(s["at"]).strftime("%H:%M") }
    assert_equal "18:50", bookable.first, "18:30 has started and 18:40 is inside the 15 minutes"
    closes = day["slots"].find { |s| Time.zone.parse(s["at"]) == at("18:50") }["closesAt"]
    assert_equal at("18:35"), Time.zone.parse(closes)
  end

  # --- the grace period ---

  test "an order placed during service can be changed and cancelled during its grace period, then not" do
    service_on!(service_grace_minutes: 3)
    travel_to at("18:30")
    sign_in @jess
    book! "19:00"
    order = @menu.orders.last
    order.update!(kitchen_seen_at: Time.zone.now)

    travel_to at("18:32")
    get "/pizza.json"
    mine = JSON.parse(response.body)["myOrders"].sole
    assert mine["editable"]
    assert mine["cancellable"]
    assert_equal at("18:33"), Time.zone.parse(mine["editableUntil"])

    edit order, "19:10", cart: [ pizza(:sweet_spicy) ]
    assert_response :success
    order.reload
    assert_equal at("19:10"), order.pickup_slot_at
    assert_nil order.kitchen_seen_at, "the change is NEW to the kitchen again"
    assert_equal at("18:33"), order.service_edit_until, "a change doesn't start a new grace period"

    travel_to at("18:33:30")
    edit order, "19:20"
    assert_response :unprocessable_content
    assert_equal "This order could be changed until 6:33pm. Email us at #{Setting.shop.email_reply_to}.", error_message
    get "/pizza.json"
    assert_not JSON.parse(response.body)["myOrders"].sole["editable"]

    put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    assert_response :unprocessable_content
    assert Order.exists?(order.id)
  end

  test "cancelling during the grace period gives the credits back" do
    service_on!
    travel_to at("18:30")
    sign_in @jess
    book! "19:00"
    order = @menu.orders.last
    balance = @jess.reload.credits

    travel_to at("18:31")
    put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    assert_response :success
    assert_not Order.exists?(order.id)
    assert_equal balance + 4, @jess.reload.credits
  end

  test "an edit during grace can't move to a time inside the cutoff, but may keep its own" do
    service_on!(service_grace_minutes: 10, service_cutoff_minutes: 5)
    travel_to at("18:30")
    sign_in @jess
    book! "18:40"
    order = @menu.orders.last

    travel_to at("18:37")
    edit order, "18:40", cart: [ pizza(:sweet_spicy) ]
    assert_response :success, "its own time, though 18:40 is now inside the cutoff"

    edit order, "18:50"
    assert_response :success

    edit order, "18:40"
    assert_response :unprocessable_content, "moving back into the cutoff is refused"
  end

  test "an order placed before the deadline stays locked during service" do
    service_on!(service_grace_minutes: 30)
    travel_to at("15:00")
    sign_in @jess
    book! "19:00"
    order = @menu.orders.last

    travel_to at("18:30")
    edit order, "19:10"
    assert_response :unprocessable_content
    assert_equal "ordering for this menu is closed", error_message
  end

  test "the grace period is fixed when the order is placed" do
    service_on!(service_grace_minutes: 2)
    travel_to at("18:30")
    sign_in @jess
    book! "19:00"
    order = @menu.orders.last
    @menu.update!(service_grace_minutes: 30)

    travel_to at("18:35")
    edit order, "19:10"
    assert_response :unprocessable_content
  end

  # --- settings ---

  test "settings validation: grace 0 to 30, cutoff 0 to 120" do
    menu = menus(:pizza_night)
    assert menu.update(service_grace_minutes: 0, service_cutoff_minutes: 0)
    assert menu.update(service_grace_minutes: 30, service_cutoff_minutes: 120)
    assert_not menu.update(service_grace_minutes: 31)
    assert_equal [ "Grace period must be 0 to 30 minutes" ], menu.errors.full_messages
    menu.reload
    assert_not menu.update(service_grace_minutes: -1)
    menu.reload
    assert_not menu.update(service_cutoff_minutes: 121)
    menu.reload
    assert_not menu.update(service_grace_minutes: 1.5)
  end

  test "the chef sets them below the menu" do
    sign_in @chef
    travel_to at("12:00")
    get "/admin/pizza/weeks/#{@menu.id}"
    assert_response :success
    assert_select "#service[data-whats-new='pizza-service-orders']" do
      assert_select "input[type=checkbox][name='service[service_orders]']:not([checked])"
      assert_select "input[name='service[service_grace_minutes]'][value='2'][max='30']"
      assert_select "input[name='service[service_cutoff_minutes]'][value='5']"
      assert_select "textarea[name='service[service_note]']", /extra 5-10 minutes/
    end
    # below the menu: after the toppings
    assert_operator response.body.index('id="toppings"'), :<, response.body.index('id="service"')

    patch "/admin/pizza/weeks/#{@menu.id}/service", params: {
      service: { service_orders: "1", service_grace_minutes: "10", service_cutoff_minutes: "8", service_note: " Give us a minute! " }
    }
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}#service"
    @menu.reload
    assert @menu.service_orders?
    assert_equal 10, @menu.service_grace_minutes
    assert_equal 8, @menu.service_cutoff_minutes
    assert_equal "Give us a minute!", @menu.service_note

    patch "/admin/pizza/weeks/#{@menu.id}/service", params: { service: { service_orders: "0", service_grace_minutes: "31" } }
    follow_redirect!
    assert_select ".pk-flash", /Grace period must be 0 to 30 minutes/
    assert @menu.reload.service_orders?, "nothing saved"
    assert_equal 10, @menu.service_grace_minutes
  end

  test "a member can't change the settings" do
    sign_in @jess
    patch "/admin/pizza/weeks/#{@menu.id}/service", params: { service: { service_orders: "1" } }
    assert_not @menu.reload.service_orders?
  end

  test "copying a week brings the settings along" do
    service_on!(service_grace_minutes: 7, service_cutoff_minutes: 12, service_note: "Hang tight")
    next_week = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    next_week.copy_from(@menu)
    next_week.reload
    assert next_week.service_orders?
    assert_equal 7, next_week.service_grace_minutes
    assert_equal 12, next_week.service_cutoff_minutes
    assert_equal "Hang tight", next_week.service_note
  end

  # --- the kitchen ---

  test "the kitchen sees an order placed during service as NEW until someone taps Got it" do
    service_on!
    travel_to at("15:00")
    sign_in @jess
    book! "18:00"
    before = @menu.orders.last
    travel_to at("18:30")
    book! "19:00"
    order = @menu.orders.last
    sign_out @jess

    sign_in @chef
    get "/admin/pizza/tonight?day=#{@day.id}"
    assert_response :success
    assert_select "#tonight-summary[data-live] [data-testid=pk-new-alert]", /1 order placed during service/
    assert_select "#pickups[data-live]"
    assert_select "#order-#{order.id} [data-testid=pk-new]", "New"
    assert_select "#order-#{order.id}", /Placed 6:30p, during service/
    assert_select "#order-#{before.id} [data-testid=pk-new]", 0, "ordered before the deadline: not new"
    assert_select "[data-testid=pk-service-on]"

    post "/admin/pizza/orders/#{order.id}/seen", params: { day_id: @day.id }
    assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}#order-#{order.id}"
    assert order.reload.kitchen_seen_at
    get "/admin/pizza/tonight?day=#{@day.id}"
    assert_select "[data-testid=pk-new]", 0
    assert_select "[data-testid=pk-new-alert]", 0
  end

  test "Picked up counts as seen" do
    service_on!
    travel_to at("18:30")
    sign_in @jess
    book! "19:00"
    order = @menu.orders.last
    sign_out @jess

    sign_in @chef
    post "/admin/pizza/orders/#{order.id}/picked_up", params: { day_id: @day.id }
    assert_not order.reload.kitchen_new?
  end
end
