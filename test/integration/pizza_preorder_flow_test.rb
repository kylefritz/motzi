require "test_helper"

# Pizza night pre-orders (#449, #489): /pizza, time slots, the per-order cap,
# toppings with stock per night or week, 86'd pizzas and toppings, opening
# with the weekly email, several orders per member, and paying by card or
# with credits.
class PizzaPreorderFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    @weekly = email_pizza_week_menu!
    menus(:week2).make_current!
    # open since the 26w50 menu was emailed Mon 12/7; deadline: Thu 12/10 at 4pm
    travel_to Time.zone.parse("2026-12-09 10:00")
    stub_payment_intent_create
    Setting.preorders_public = true # launched; the hidden gate is tested in pizza_preorder_gate_test.rb
  end

  def teardown
    Setting.preorders_public = false
    Setting.pizza_credits = false
    travel_back
  end

  def slot(time)
    Time.zone.parse("2026-12-10 #{time}")
  end

  # modifiers are fixture names or Modifier records
  def pizza(item, *modifiers, quantity: 1, day: @day)
    { item_id: items(item).id, quantity: quantity, pickup_day_id: day.id,
      modifier_ids: modifiers.map { |m| m.is_a?(Modifier) ? m.id : modifiers(m).id } }
  end

  # A second pizza night in the same menu: Saturday 12/12, 5 to 6pm
  def add_saturday!
    @menu.pickup_days.create!(
      pickup_at: Time.zone.parse("2026-12-12 17:00"), pickup_end_at: Time.zone.parse("2026-12-12 18:00"),
      order_deadline_at: Time.zone.parse("2026-12-12 15:00"), slot_minutes: 10, slot_capacity: 2
    )
  end

  # A topping plain red pizzas may have
  def topping!(name, price)
    @menu.modifiers.create!(name: name, price: price, menu_items: [ menu_items(:pizza_plain_red) ])
  end

  # Pay with credits as the signed-in member
  def credit_params(cart, at: "18:00", **overrides)
    { menu_id: @menu.id, cart: cart, pickup_slot_at: slot(at).iso8601, pay_with: "credits",
      phone: "410-555-0199" }.merge(overrides)
  end

  # Gives the member exactly this many credits
  def set_credits!(user, credits)
    CreditItem.create!(user: user, quantity: credits - user.credits, memo: "test")
    assert_equal credits, user.credits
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

  test "current_preorder is the next pre-order menu with a pickup day to come" do
    assert_equal @menu, Menu.current_preorder
    assert @menu.current?

    @menu.update!(opens_at: nil)
    assert_equal @menu, Menu.current_preorder, "opens_at is no longer used (#489)"

    travel_to Time.zone.parse("2026-12-11 09:00") do
      assert_nil Menu.current_preorder, "gone the day after pizza night"
    end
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

  test "/pizza.json gives a pizza's photo as a resized picture, and null without one" do
    items(:plain_red).image.attach(fixture_file_upload("pizza-imagev23.png", "image/png"))
    get "/pizza.json"
    json = JSON.parse(response.body)
    validate_json_schema :preorder, response.body

    plain = json["items"].find { |i| i["name"] == "Plain Red Pizza" }
    spicy = json["items"].find { |i| i["name"] == "Sweet & Spicy Pizza" }
    assert_match %r{\A/rails/active_storage/representations/redirect/.+/plain-red-pizza\.png\z}, plain["image"]
    refute_includes response.body, "imagev23", "the uploaded file's name never shows"
    assert_nil spicy["image"]
  end

  # #489: the menu lives in the Pizza tab on /menu; /pizza keeps the link
  # preview card for Instagram and texts, then sends the browser on
  test "/pizza is a preview card that sends you to /menu#pizza" do
    get "/pizza"
    assert_response :success
    assert_select "title", /Pizza Mazone/
    assert_select "meta[property='og:title'][content='Pizza Mazone']"
    assert_select "meta[http-equiv='refresh'][content='0; url=/menu#pizza']"
    assert_select "a#pizza-menu-link[href='/menu#pizza']"

    get "/pizza", params: { uid: "abc123" }
    assert_select "a#pizza-menu-link[href='/menu?uid=abc123#pizza']"

    get "/preorder"
    assert_redirected_to "/menu#pizza"
  end

  test "an admin's preview of a pre-order menu opens it in the Pizza tab" do
    sign_in users(:kyle)
    get "/pizza", params: { menu_id: @menu.id }
    assert_select "a#pizza-menu-link[href='/menu?pizza_menu_id=#{@menu.id}#pizza']"

    get "/menu", params: { pizza_menu_id: @menu.id }
    assert_select "#react-menu[data-pizza-menu-id='#{@menu.id}']"
  end

  test "/pizza.json with no pre-order menu" do
    travel_to Time.zone.parse("2026-12-11 09:00")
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

  test "a card order owes the full price: no pay what you can" do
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

  test "ordering opens when the week's regular menu is emailed and closes at the deadline" do
    weekly = @weekly
    weekly.update!(emailed_at: nil)
    assert_equal weekly, @menu.weekly_menu
    assert @menu.not_open_yet?

    get "/pizza.json"
    menu_json = JSON.parse(response.body)["menu"]
    assert_equal "opens_with_weekly_menu", menu_json["orderingStatus"]
    assert menu_json["notOpenYet"]
    assert_match "Orders open when this week's menu goes out", @menu.preorder_summary

    place order_params([ pizza(:plain_red) ])
    assert_response :unprocessable_content
    assert_equal "Orders open when this week's menu goes out", JSON.parse(response.body)["message"]

    weekly.update!(emailed_at: Time.zone.now)
    refute @menu.reload.not_open_yet?
    get "/pizza.json"
    assert_equal "open", JSON.parse(response.body)["menu"]["orderingStatus"]
    place order_params([ pizza(:plain_red) ])
    assert_response :success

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

  test "admins can order before the week's menu is emailed" do
    @weekly.update!(emailed_at: nil)
    sign_in users(:kyle)
    place order_params([ pizza(:plain_red) ]).except(:email)
    assert_response :success
    get "/pizza.json"
    menu_json = JSON.parse(response.body)["menu"]
    assert_equal "opens_with_weekly_menu", menu_json["orderingStatus"]
    assert menu_json["adminCanOrder"]
  end

  test "pizza is card only while credits for pizza are switched off" do
    jess = users(:jess)
    set_credits!(jess, 20)
    sign_in jess

    get "/pizza.json"
    assert_equal false, JSON.parse(response.body)["member"]["canPayWithCredits"]

    assert_no_difference "Order.count" do
      place credit_params([ pizza(:plain_red) ])
    end
    assert_response :unprocessable_content
    assert_equal "Pizza can't be paid for with credits right now. Please pay by card", JSON.parse(response.body)["message"]
    assert_equal 20, jess.credits

    place order_params([ pizza(:plain_red) ]).except(:email)
    assert_response :success
    assert_equal BigDecimal("30"), Order.last.stripe_charge_amount
  end

  test "a member pays with credits: the pie's credits plus its toppings, rounded up" do
    Setting.pizza_credits = true
    jess = users(:jess)
    set_credits!(jess, 20)
    sausage = topping!("Sausage", 4)
    honey = topping!("Hot honey", 2)
    mushroom = topping!("Mushroom", 4)
    sign_in jess

    # $30 / 4 credits = $7.50 a credit; $4 + $2 of toppings is 1 more credit
    assert_difference "Order.count", 1 do
      perform_enqueued_jobs { place credit_params([ pizza(:plain_red, sausage, honey) ], at: "18:00") }
    end
    assert_response :success
    validate_json_schema :preorder, response.body
    order = Order.last
    assert_nil order.stripe_charge_amount, "a credit order"
    assert_equal [ 5 ], order.order_items.map(&:credits)
    assert_equal 15, jess.credits
    json = JSON.parse(response.body)
    assert_equal "credits", json["placedOrder"]["paidWith"]
    assert_equal 5, json["placedOrder"]["credits"]
    assert_equal 15, json["member"]["credits"]

    # a second pickup time on the same menu is a second order: $4 + $4 is 2
    # more credits, a plain pie is 4
    assert_difference "Order.count", 1 do
      place credit_params([ pizza(:plain_red, sausage, mushroom), pizza(:sweet_spicy) ], at: "18:10")
    end
    assert_response :success
    assert_equal [ 4, 6 ], Order.last.order_items.map(&:credits).sort
    assert_equal 5, jess.credits
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL

    get "/pizza.json"
    json = JSON.parse(response.body)
    validate_json_schema :preorder, response.body
    assert_equal [ slot("18:00"), slot("18:10") ], json["myOrders"].map { |o| Time.zone.parse(o["pickupSlotAt"]) }
    assert_equal [ 5, 10 ], json["myOrders"].map { |o| o["credits"] }
    assert_equal %w[credits credits], json["myOrders"].map { |o| o["paidWith"] }
    assert_equal 5, json["member"]["credits"]
    plain = json["items"].find { |i| i["name"] == "Plain Red Pizza" }
    assert_equal [ 4, 7.5 ], [ plain["credits"], plain["creditValue"] ]
  end

  test "credits must cover the whole order" do
    Setting.pizza_credits = true
    jess = users(:jess)
    set_credits!(jess, 7)
    sign_in jess
    assert_no_difference "Order.count" do
      place credit_params([ pizza(:plain_red, quantity: 2) ])
    end
    assert_response :unprocessable_content
    assert_equal "This order takes 8 credits and you have 7. Pay by card instead, or buy more credits.",
                 JSON.parse(response.body)["message"]
    assert_equal 7, jess.credits
  end

  test "guests pay by card: credits need a signed-in member" do
    Setting.pizza_credits = true
    assert_no_difference "Order.count" do
      place credit_params([ pizza(:plain_red) ], email: "pizza.fan@example.com", first_name: "Pizza")
    end
    assert_response :unprocessable_content
    assert_equal "Sign in to pay with credits", JSON.parse(response.body)["message"]
  end

  test "a signed-in member can book several pickup times by card" do
    sign_in users(:jess)
    [ "18:00", "18:40" ].each do |at|
      place order_params([ pizza(:plain_red) ], at: at).except(:email)
      assert_response :success
    end
    orders = users(:jess).orders.where(menu: @menu)
    assert_equal 2, orders.count
    assert_equal [ BigDecimal("30") ] * 2, orders.map(&:stripe_charge_amount)
  end

  test "an 86'd topping or a pizza switched off can't be ordered" do
    modifiers(:basil).update!(available: false)
    menu_items(:pizza_sweet_spicy).update!(available: false)

    get "/pizza.json"
    json = JSON.parse(response.body)
    validate_json_schema :preorder, response.body
    refute json["modifiers"].find { |m| m["name"] == "Extra basil" }["available"]
    refute json["items"].find { |i| i["name"] == "Sweet & Spicy Pizza" }["available"]
    assert json["items"].find { |i| i["name"] == "Plain Red Pizza" }["available"]
    assert json["items"].find { |i| i["name"] == "Sweet & Spicy Pizza" }["vegan"]

    assert_no_difference "Order.count" do
      place order_params([ pizza(:plain_red, :basil) ])
    end
    assert_equal "Extra basil is out tonight. Please remove it", JSON.parse(response.body)["message"]

    assert_no_difference "Order.count" do
      place order_params([ pizza(:sweet_spicy) ])
    end
    assert_equal "Sweet & Spicy Pizza is off the menu tonight. Please remove it", JSON.parse(response.body)["message"]

    place order_params([ pizza(:plain_red, :pepperoni) ])
    assert_response :success
  end

  test "pizzas have no stock of their own" do
    menu_item_pickup_days(:pizza_plain_red_thu).update!(limit: 0)
    assert_difference -> { @menu.orders.count }, 1 do
      place order_params([ pizza(:plain_red) ])
    end
    assert_response :success
    assert_equal [ items(:plain_red).id ], @menu.orders.last.order_items.map(&:item_id)
  end

  test "night stock counts each pickup day; week stock counts the whole menu" do
    saturday = add_saturday!
    sat = ->(time) { Time.zone.parse("2026-12-12 #{time}").iso8601 }
    pepperoni = modifiers(:pepperoni) # 3 per night

    place order_params([ pizza(:plain_red, :pepperoni, quantity: 2) ], at: "18:00", email: "a@example.com")
    place order_params([ pizza(:plain_red, :pepperoni) ], at: "18:10", email: "b@example.com")
    assert_response :success
    place order_params([ pizza(:plain_red, :pepperoni) ], at: "18:20", email: "c@example.com")
    assert_equal "Pepperoni is sold out. Please remove it", JSON.parse(response.body)["message"]

    # Saturday has its own 3, and every pizza is offered on every day
    place order_params([ pizza(:plain_red, :pepperoni, quantity: 2, day: saturday) ],
                       pickup_slot_at: sat.call("17:00"), email: "d@example.com")
    assert_response :success

    get "/pizza.json"
    json = JSON.parse(response.body)
    pepperoni_json = json["modifiers"].find { |m| m["id"] == pepperoni.id }
    assert_equal "night", pepperoni_json["limitPeriod"]
    assert_equal [ 0, 1 ], pepperoni_json["pickupDays"].map { |d| d["remaining"] }
    assert_equal 2, json["pickupDays"].size
    assert_equal [ 15, 6 ], json["pickupDays"].map { |d| d["slots"].size }

    # 6 per week: 5 are spoken for, on either day
    pepperoni.update!(limit_period: "week", limit: 6)
    place order_params([ pizza(:plain_red, :pepperoni, quantity: 2, day: saturday) ],
                       pickup_slot_at: sat.call("17:10"), email: "e@example.com")
    assert_equal "Only 1 Pepperoni left. Please update your order", JSON.parse(response.body)["message"]
    get "/pizza.json"
    assert_equal [ 1, 1 ], JSON.parse(response.body)["modifiers"].find { |m| m["id"] == pepperoni.id }["pickupDays"].map { |d| d["remaining"] }

    # No limit: the number is ignored
    pepperoni.update!(limit_period: nil)
    place order_params([ pizza(:plain_red, :pepperoni, quantity: 2, day: saturday) ],
                       pickup_slot_at: sat.call("17:10"), email: "e@example.com")
    assert_response :success
  end

  test "each pickup day closes at its own deadline" do
    saturday = add_saturday!
    travel_to Time.zone.parse("2026-12-10 16:30")

    place order_params([ pizza(:plain_red) ])
    assert_response :unprocessable_content
    assert_equal "Ordering for Thursday 12/10 is closed", JSON.parse(response.body)["message"]

    place order_params([ pizza(:plain_red, day: saturday) ], pickup_slot_at: Time.zone.parse("2026-12-12 17:30").iso8601)
    assert_response :success

    get "/pizza.json"
    json = JSON.parse(response.body)
    assert_equal "open", json["menu"]["orderingStatus"]
    assert_equal [ true, false ], json["pickupDays"].map { |d| d["orderingClosed"] }
    assert_match "Thursday 12/10, pickup 6:00pm–8:30pm and Saturday 12/12, pickup 5:00pm–6:00pm. " \
                 "Order by Sat 12/12 at 3:00pm.", @menu.reload.preorder_summary
  end
end
