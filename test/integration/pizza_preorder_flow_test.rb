require "test_helper"

# Pizza night pre-orders (#449): /pizza, time slots, the per-order cap,
# toppings with stock, and the card-only fixed price.
class PizzaPreorderFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    menus(:week2).make_current!
    # open: Tue 12/8 at noon; deadline: Thu 12/10 at 4pm
    travel_to Time.zone.parse("2026-12-09 10:00")
    stub_payment_intent_create
    Setting.preorders_public = true # launched; the hidden gate is tested in pizza_preorder_gate_test.rb
  end

  def teardown
    Setting.preorders_public = false
    travel_back
  end

  def slot(time)
    Time.zone.parse("2026-12-10 #{time}")
  end

  def pizza(item, *modifiers, quantity: 1)
    { item_id: items(item).id, quantity: quantity, pickup_day_id: @day.id,
      modifier_ids: modifiers.map { |m| modifiers(m).id } }
  end

  def order_params(cart, at: "18:00", price: nil, **overrides)
    price ||= cart.sum { |line| (Item.find(line[:item_id]).price + Modifier.where(id: line[:modifier_ids]).sum(:price)) * line[:quantity] }
    {
      menu_id: @menu.id, cart: cart, pickup_slot_at: slot(at).iso8601, comments: "light on the sauce",
      email: "pizza.fan@example.com", first_name: "Pizza", last_name: "Fan", phone: "410-555-0100",
      price: price, confirmation_token_id: stripe_confirmation_token
    }.merge(overrides)
  end

  def place(params)
    post "/orders.json", params: params, as: :json
  end

  test "current_preorder is the next pre-order menu with an opens_at" do
    assert_equal @menu, Menu.current_preorder
    assert @menu.current?

    travel_to Time.zone.parse("2026-12-11 09:00") do
      assert_nil Menu.current_preorder, "gone the day after pizza night"
    end

    @menu.update!(opens_at: nil)
    assert_nil Menu.current_preorder, "a menu without opens_at isn't published"
  end

  test "/pizza.json shows the menu, slots, toppings and what each pizza allows" do
    get "/pizza.json"
    assert_response :success
    json = JSON.parse(response.body)
    validate_json_schema :preorder, response.body

    assert_equal "Pizza Mazone", json["menu"]["name"]
    assert_equal 2, json["menu"]["maxPerOrder"]
    refute json["menu"]["notOpenYet"]
    refute json["menu"]["orderingClosed"]

    slots = json["pickupDays"].first["slots"]
    assert_equal 15, slots.size, "6:00 to 8:20, every 10 minutes"
    assert_equal [ 2 ], slots.map { |s| s["remaining"] }.uniq

    plain = json["items"].find { |i| i["name"] == "Plain Red Pizza" }
    spicy = json["items"].find { |i| i["name"] == "Sweet & Spicy Pizza" }
    assert_equal [ modifiers(:pepperoni).id, modifiers(:basil).id ].sort, plain["modifierIds"].sort
    assert_equal [ modifiers(:basil).id ], spicy["modifierIds"]
    assert_equal 3, json["modifiers"].find { |m| m["name"] == "Pepperoni" }["remaining"]
    assert_nil json["modifiers"].find { |m| m["name"] == "Extra basil" }["remaining"]
  end

  test "/pizza renders for guests with a preview card" do
    get "/pizza"
    assert_response :success
    assert_select "title", /Pizza Mazone/
    assert_select "meta[property='og:title'][content='Pizza Mazone']"
    assert_select "#react-preorder"
  end

  test "/pizza.json with no pre-order menu" do
    @menu.update!(opens_at: nil)
    get "/pizza.json"
    assert_response :success
    assert_nil JSON.parse(response.body)["menu"]
    validate_json_schema :preorder, response.body
  end

  test "guest orders two pizzas with toppings for a slot" do
    cart = [ pizza(:plain_red, :pepperoni, :basil), pizza(:sweet_spicy) ]
    assert_difference "Order.count", 1 do
      perform_enqueued_jobs { place order_params(cart, at: "18:20") }
    end
    assert_response :success
    validate_json_schema :preorder, response.body

    order = Order.last
    assert_equal slot("18:20"), order.pickup_slot_at
    assert_equal "light on the sauce", order.comments
    assert_equal BigDecimal("63"), order.stripe_charge_amount, "$30 + $3 pepperoni + $0 basil + $30"
    assert_equal BigDecimal("63"), order.retail_price
    plain = order.order_items.find_by(item: items(:plain_red))
    assert_equal BigDecimal("33"), plain.price
    assert_equal "Plain Red Pizza + Pepperoni, Extra basil", plain.display_name
    assert_equal [ modifiers(:pepperoni), modifiers(:basil) ].sort, plain.modifiers.sort
    assert_equal "410-555-0100", order.user.phone

    json = JSON.parse(response.body)
    assert_equal order.id, json["placedOrder"]["id"]
    assert_equal 0, json["pickupDays"].first["slots"].find { |s| Time.zone.parse(s["at"]) == slot("18:20") }["remaining"]

    # Stripe was asked for $63 and told the slot and toppings
    assert_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL do |request|
      posted = Rack::Utils.parse_nested_query(request.body)
      posted["amount"] == "6300" &&
        posted["metadata"]["purchase_pickup_slot_at"] == slot("18:20").iso8601 &&
        posted["metadata"]["purchase_cart"].include?(":#{[ modifiers(:pepperoni).id, modifiers(:basil).id ].sort.join('.')}")
    end

    mail = ActionMailer::Base.deliveries.last
    assert_match "Pepperoni", mail.text_part.body.to_s
    assert_match "6:20pm", mail.text_part.body.to_s
  end

  test "the webhook records a 3D Secure pre-order with its slot and toppings" do
    cart = [ pizza(:plain_red, :pepperoni) ]
    stub_payment_intent_create(status: "requires_action")
    place order_params(cart, at: "19:00")
    assert JSON.parse(response.body)["requiresAction"]

    intent = created_payment_intent.merge(status: "succeeded")
    order = StripeCheckout::Fulfillment.record!(Stripe::PaymentIntent.construct_from(intent))
    assert_equal slot("19:00"), order.pickup_slot_at
    assert_equal [ modifiers(:pepperoni) ], order.order_items.first.modifiers.to_a
    assert_equal BigDecimal("33"), order.order_items.first.price
  end

  test "no more than max_per_order pizzas" do
    assert_no_difference "Order.count" do
      place order_params([ pizza(:plain_red, quantity: 2), pizza(:sweet_spicy) ])
    end
    assert_response :unprocessable_content
    assert_match "2 max per order", JSON.parse(response.body)["message"]
  end

  test "a full slot takes no more pizzas, another slot does" do
    place order_params([ pizza(:plain_red) ], at: "18:30", email: "first@example.com")
    assert_response :success

    assert_no_difference "Order.count" do
      place order_params([ pizza(:plain_red, quantity: 2) ], at: "18:30", email: "second@example.com")
    end
    assert_response :unprocessable_content
    assert_match "Only 1 left at 6:30pm", JSON.parse(response.body)["message"]

    place order_params([ pizza(:plain_red) ], at: "18:30", email: "second@example.com")
    assert_response :success
    place order_params([ pizza(:plain_red) ], at: "18:30", email: "third@example.com")
    assert_match "6:30pm is full", JSON.parse(response.body)["message"]
  end

  test "a slot must be one of the pickup day's slots" do
    [ nil, "17:50", "18:05", "20:30" ].each do |at|
      params = order_params([ pizza(:plain_red) ])
      params[:pickup_slot_at] = at && slot(at).iso8601
      assert_no_difference("Order.count") { place params }
      assert_response :unprocessable_content
      assert_equal "Pick a pickup time", JSON.parse(response.body)["message"], at.inspect
    end
  end

  test "a topping a pizza doesn't allow is rejected" do
    assert_no_difference "Order.count" do
      place order_params([ pizza(:sweet_spicy, :pepperoni) ])
    end
    assert_response :unprocessable_content
    assert_match "can't have Pepperoni", JSON.parse(response.body)["message"]
  end

  test "a topping's stock runs out" do
    place order_params([ pizza(:plain_red, :pepperoni, quantity: 2) ], at: "18:00", email: "a@example.com")
    assert_response :success

    place order_params([ pizza(:plain_red, :pepperoni, quantity: 2) ], at: "18:10", email: "b@example.com")
    assert_response :unprocessable_content
    assert_match "Only 1 Pepperoni left", JSON.parse(response.body)["message"]

    place order_params([ pizza(:plain_red, :pepperoni) ], at: "18:10", email: "b@example.com")
    assert_response :success
    place order_params([ pizza(:plain_red, :pepperoni) ], at: "18:20", email: "c@example.com")
    assert_match "Pepperoni is sold out", JSON.parse(response.body)["message"]
  end

  test "the full price is owed: no pay what you can, no credits" do
    assert_no_difference "Order.count" do
      place order_params([ pizza(:plain_red, :pepperoni) ], price: 30)
    end
    assert_match "minimum for this order is $33.00", JSON.parse(response.body)["message"]

    sign_in users(:jess)
    params = order_params([ pizza(:plain_red) ]).except(:email, :price, :confirmation_token_id)
    assert_no_difference("Order.count") { place params }
    assert_response :unprocessable_content
  end

  test "a phone number is required" do
    assert_no_difference "Order.count" do
      place order_params([ pizza(:plain_red) ], phone: "")
    end
    assert_match "phone number", JSON.parse(response.body)["message"]
  end

  test "ordering opens at opens_at and closes at the deadline" do
    travel_to Time.zone.parse("2026-12-08 11:59") do
      place order_params([ pizza(:plain_red) ])
      assert_response :unprocessable_content
      assert_equal "pre-orders open Tuesday 12/8 at 12pm", JSON.parse(response.body)["message"]
    end
    travel_to Time.zone.parse("2026-12-10 16:01") do
      place order_params([ pizza(:plain_red) ])
      assert_response :unprocessable_content
      assert_match "closed", JSON.parse(response.body)["message"]
    end
  end

  test "a customer can place a second order for a bigger group" do
    2.times { |i| place order_params([ pizza(:plain_red, quantity: 2) ], at: "18:0#{i}".sub("18:01", "18:10")) }
    assert_equal 2, User.find_by(email: "pizza.fan@example.com").orders.where(menu: @menu).count
  end

  test "customers can't edit a pre-order" do
    place order_params([ pizza(:plain_red) ])
    order = Order.last
    sign_in order.user
    put "/orders/#{order.id}.json", params: { cart: [ pizza(:plain_red, quantity: 2) ] }, as: :json
    assert_response :unprocessable_content
    assert_match "To change a pre-order", JSON.parse(response.body)["message"]
  end

  test "copying a pre-order menu brings toppings, allowed pairs and slots" do
    next_week = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    next_week.copy_from(@menu)

    day = next_week.pickup_days.first
    assert_equal [ 10, 2 ], [ day.slot_minutes, day.slot_capacity ]
    assert_equal Time.zone.parse("2026-12-17 20:30"), day.pickup_end_at
    assert_equal [ "Pepperoni", "Extra basil" ], next_week.modifiers.map(&:name)
    plain = next_week.menu_items.find_by(item: items(:plain_red))
    assert_equal [ "Extra basil", "Pepperoni" ], plain.modifiers.map(&:name).sort
  end
end
