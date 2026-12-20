require "test_helper"

# Filling pickup times by hand from the kitchen's Orders tab: walk-ins sold on
# Square take a place, and times close to online orders. Neither is an order.
class PizzaWalkInsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    email_pizza_week_menu!
    menus(:week2).make_current!
    Setting.preorders_public = true
    travel_to Time.zone.parse("2026-12-09 10:00")
    @chef = User.create!(first_name: "Pizza", last_name: "Chef", email: "chef@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
    sign_in @chef
  end

  def teardown
    Setting.preorders_public = false
    travel_back
  end

  def at(time)
    Time.zone.parse("2026-12-10 #{time}")
  end

  def act(action, time = nil, **params)
    post "/admin/pizza/days/#{@day.id}/slots/#{action}", params: { at: time && at(time).iso8601 }.compact.merge(params)
  end

  def status(time)
    PickupDay.find(@day.id).slot_statuses.find { |s| s.at == at(time) }
  end

  def book!(time, user: users(:ljf), quantity: 1, card: 30)
    order = @menu.orders.create!(user: user, pickup_slot_at: at(time), stripe_charge_amount: card,
                                 stripe_charge_id: "ch_#{SecureRandom.hex(4)}")
    order.order_items.create!(item: items(:plain_red), pickup_day: @day, quantity: quantity)
    order
  end

  # A signed-out customer's order for `pies` plain pizzas
  def order_online(time, pies: 1)
    sign_out @chef
    post "/orders.json", as: :json, params: {
      menu_id: @menu.id, pickup_slot_at: at(time).iso8601, price: items(:plain_red).price * pies,
      cart: [ { item_id: items(:plain_red).id, quantity: pies, pickup_day_id: @day.id, modifier_ids: [] } ],
      email: "fan@example.com", first_name: "Pizza", last_name: "Fan", phone: "410-555-0100",
      confirmation_token_id: stripe_confirmation_token
    }
  ensure
    sign_in @chef
  end

  def remaining_online(time)
    get "/pizza.json"
    JSON.parse(response.body)["pickupDays"].first["slots"]
        .find { |s| Time.zone.parse(s["at"]) == at(time) }["remaining"]
  end

  test "a walk-in takes a place, shows on the Orders tab, and can be undone" do
    act :add_walk_in, "18:10"
    assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}#slot-#{at("18:10").to_i}"
    assert_equal 1, remaining_online("18:10")

    act :add_walk_in, "18:10"
    assert_equal 0, remaining_online("18:10")
    act :add_walk_in, "18:10"
    follow_redirect!
    assert_select ".pk-flash", /6:10p has no open places/
    assert_select "#slot-#{at("18:10").to_i}" do |row|
      assert_select row, "[data-testid=walk-in-count]", "2 walk-ins"
      assert_equal %w[walk-in walk-in], css_select(row, "circle").map { |c| c["data-booked"] }
    end

    3.times { act :remove_walk_in, "18:10" }
    assert_equal 0, status("18:10").walk_ins, "never below none"
    assert_equal 2, remaining_online("18:10")
  end

  test "customers can't order into a filled or closed time, and aren't charged" do
    act :add_walk_in, "18:10"
    act :close, "18:30"
    stub_payment_intent_create
    assert_no_difference "Order.count" do
      order_online "18:10", pies: 2
      assert_response :unprocessable_content
      assert_match "Only 1 left at 6:10pm", response.body
      order_online "18:30"
      assert_response :unprocessable_content
      assert_match "6:30pm is full", response.body
    end
    assert_not_requested :post, STRIPE_PAYMENT_INTENTS_URL

    assert_difference "Order.count", 1 do
      order_online "18:10"
      assert_response :success
    end
  end

  test "closing from a time closes it and every later one, and one tap opens them all" do
    booked = book!("19:40")
    act :close, "19:30", and_later: 1
    closed = PickupDay.find(@day.id).slot_statuses.select(&:closed)
    assert_equal @day.slot_times.select { |t| t >= at("19:30") }, closed.map(&:at)
    assert_equal 2, remaining_online("19:20")
    assert_equal 0, remaining_online("19:40")
    assert_equal at("19:40"), booked.reload.pickup_slot_at

    act :open, "19:30"
    assert_equal 2, remaining_online("19:30")
    act :open, nil, all: 1
    assert_equal 1, remaining_online("19:40"), "the order there still counts"
    assert_equal 2, remaining_online("20:20")
  end

  test "opening a time again brings its walk-ins back" do
    act :add_walk_in, "18:10"
    act :close, "18:10"
    act :add_walk_in, "18:10"
    assert_equal 1, status("18:10").walk_ins, "a closed time takes no more walk-ins"
    act :open, "18:10"
    assert_equal 1, remaining_online("18:10")
  end

  test "a customer keeps and edits the order they have at a time that has since closed, but can't add to it" do
    member = users(:ljf)
    order = book!("18:10", user: member, card: 100)
    act :close, "18:10"
    sign_out @chef
    sign_in member
    line = { item_id: items(:plain_red).id, pickup_day_id: @day.id, modifier_ids: [] }
    put "/orders/#{order.id}.json", as: :json, params: { pickup_slot_at: at("18:10").iso8601, comments: "well done", cart: [ line.merge(quantity: 1) ] }
    assert_response :success
    assert_equal "well done", order.reload.comments

    put "/orders/#{order.id}.json", as: :json, params: { pickup_slot_at: at("18:10").iso8601, cart: [ line.merge(quantity: 2) ] }
    assert_response :unprocessable_content
    assert_equal 1, order.reload.order_items.sum(:quantity)
  end

  test "walk-ins and closed times aren't sales: no order, label, email or payout" do
    book!("18:00")
    before = PizzaKitchen.accounting(@menu)
    labels = PizzaKitchen.labels_for(@day).size
    assert_no_enqueued_emails do
      assert_no_difference [ "Order.count", "OrderItem.count" ] do
        act :add_walk_in, "18:10"
        act :close, "19:30", and_later: 1
      end
    end
    after = PizzaKitchen.accounting(@menu)
    assert_equal [ before.sales, before.payout, before.pies ], [ after.sales, after.payout, after.pies ]
    assert_equal labels, PizzaKitchen.labels_for(@day).size
  end

  test "the next open time skips full, closed and too-soon times" do
    @menu.update!(service_orders: true, service_cutoff_minutes: 10)
    travel_to at("18:05")
    book!("18:20", quantity: 2)
    act :add_walk_in, "18:30"
    act :close, "18:40"
    get "/admin/pizza/tonight", params: { day: @day.id }
    # 6:10 is under the 10 minutes' notice online orders get, too
    assert_select "[data-testid=wait-1]", /6:30p\s+about 25 min/
    assert_select "[data-testid=wait-2]", /6:50p\s+about 45 min/

    # before the deadline, the site sells any time that hasn't started
    @day.update!(order_deadline_at: at("20:20"))
    get "/admin/pizza/tonight", params: { day: @day.id }
    assert_select "[data-testid=wait-1]", /6:10p\s+about 5 min/

    act :close, "18:10", and_later: 1
    get "/admin/pizza/tonight", params: { day: @day.id }
    assert_select "[data-testid=wait-none]"
  end

  test "Prep counts walk-ins and open places, so closing times means less dough" do
    book!("18:00", quantity: 2)
    act :add_walk_in, "18:10"
    act :close, "18:30", and_later: 1
    get "/admin/pizza/prep", params: { day: @day.id }
    # open: 1 at 6:10 and 2 at 6:20
    assert_select "[data-testid=prep-walk-ins]", /Plus 1 walk-in\.\s+3 places still open, so 6 at most/
  end

  test "only the kitchen can fill times, and only the night's own times" do
    act :add_walk_in, "18:05"
    assert_redirected_to(/#walk-ins/)
    act :close, nil
    assert_equal 0, PickupSlotHold.count

    sign_out @chef
    act :add_walk_in, "18:10"
    assert_redirected_to "/users/sign_in"
    sign_in users(:ljf)
    act :close, "18:10"
    assert_equal 0, PickupSlotHold.count
  end

  test "copying last week doesn't copy walk-ins or closed times, and an unused night can still be deleted" do
    act :close, "18:10"
    night = PickupDay.find(@day.id)
    copy = Menu.create!(name: "Next", week_id: "26w51", menu_type: "preorder")
    copy.copy_from(@menu)
    assert_equal 0, copy.reload.pickup_days.first.slot_holds.count
    assert night.destroy
    assert_equal 0, PickupSlotHold.count
  end
end
