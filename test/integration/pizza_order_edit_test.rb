require "test_helper"

# Members change or cancel their own pizza orders (#489): another time or
# night, other pies and toppings, a new note. Credit orders are repriced in
# credits; card orders may change as long as the total doesn't go up, and
# can't be cancelled here (that needs a refund).
class PizzaOrderEditTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    email_pizza_week_menu!
    menus(:week2).make_current!
    # open since the 26w50 menu was emailed Mon 12/7; deadline: Thu 12/10 at 4pm
    travel_to Time.zone.parse("2026-12-09 10:00")
    stub_payment_intent_create
    Setting.preorders_public = true
    @jess = users(:jess)
    @jess.update!(phone: "410-555-0199")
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

  def set_credits!(user, credits)
    CreditItem.create!(user: user, quantity: credits - user.credits, memo: "test")
  end

  # jess books with credits, signed in, back when pizza took credits. The
  # switch (Setting.pizza_credits) goes off again right after, so every test
  # here also shows an existing credit order can be changed and cancelled
  # while new credit orders are refused.
  def book_with_credits!(cart, at: "18:00", credits: 20)
    set_credits!(@jess, credits)
    sign_in @jess
    Setting.pizza_credits = true
    post "/orders.json", params: { menu_id: @menu.id, cart: cart, pickup_slot_at: slot(at).iso8601, pay_with: "credits" }, as: :json
    assert_response :success
    @jess.orders.where(menu: @menu).last
  ensure
    Setting.pizza_credits = false
  end

  # a guest pays by card, then signs in
  def book_with_card!(cart, at: "18:00")
    price = cart.sum { |line| (Item.find(line[:item_id]).price + Modifier.where(id: line[:modifier_ids]).sum(:price)) * line[:quantity] }
    post "/orders.json", params: {
      menu_id: @menu.id, cart: cart, pickup_slot_at: slot(at).iso8601,
      email: "pizza.fan@example.com", first_name: "Pizza", last_name: "Fan", phone: "410-555-0100",
      price: price, confirmation_token_id: stripe_confirmation_token
    }, as: :json
    assert_response :success
    order = Order.last
    sign_in order.user
    order
  end

  # Another member's order, straight into the database
  def someone_books!(cart, at:)
    order = @menu.orders.create!(user: users(:ljf), pickup_slot_at: slot(at))
    cart.each { |line| order.order_items.create!(**line, credits: 4) }
    order
  end

  def edit(order, cart, at: "18:00", comments: nil)
    put "/orders/#{order.id}.json", params: { cart: cart, pickup_slot_at: slot(at).iso8601, comments: comments }, as: :json
  end

  def error_message
    JSON.parse(response.body)["message"]
  end

  test "a member changes their pies, time and note, and is charged the new credits" do
    order = book_with_credits!([ pizza(:plain_red) ])
    assert_equal 16, @jess.credits

    get "/pizza.json"
    mine = JSON.parse(response.body)["myOrders"].sole
    validate_json_schema :preorder, response.body
    assert mine["editable"]
    assert mine["cancellable"]
    assert_equal [ { "name" => "Plain Red Pizza", "itemId" => items(:plain_red).id, "quantity" => 1, "price" => 30.0, "modifierIds" => [] } ],
                 mine["items"]

    assert_enqueued_emails 1 do
      edit order, [ pizza(:plain_red, :pepperoni), pizza(:sweet_spicy) ], at: "18:30", comments: "no basil"
    end
    assert_response :success
    validate_json_schema :preorder, response.body

    order.reload
    assert_equal slot("18:30"), order.pickup_slot_at
    assert_equal "no basil", order.comments
    assert_equal [ "Plain Red Pizza + Pepperoni", "Sweet & Spicy Pizza" ], order.order_items.order(:id).map(&:display_name)
    assert_equal 9, order.credits, "4 + 1 for pepperoni, and 4"
    assert_equal 11, @jess.reload.credits
    assert_equal 1, @menu.orders.count, "the same order, changed"
  end

  test "moving to a full time is refused; staying in your own full time is fine" do
    order = book_with_credits!([ pizza(:plain_red, quantity: 2) ])
    someone_books!([ pizza(:sweet_spicy, quantity: 2) ], at: "18:10")

    edit order, [ pizza(:plain_red, quantity: 2) ], at: "18:10"
    assert_response :unprocessable_content
    assert_equal "6:10pm is full. Please pick another time", error_message
    assert_equal slot("18:00"), order.reload.pickup_slot_at

    edit order, [ pizza(:plain_red), pizza(:sweet_spicy) ], at: "18:00"
    assert_response :success, "18:00 is full only with jess's own pies"
  end

  test "keeping a topping that has since sold out is fine; adding more isn't" do
    order = book_with_credits!([ pizza(:plain_red, :pepperoni) ])
    someone_books!([ pizza(:plain_red, :pepperoni, quantity: 2) ], at: "18:20") # pepperoni: 3 a night, all gone

    edit order, [ pizza(:plain_red, :pepperoni) ], at: "18:10", comments: "well done"
    assert_response :success

    edit order, [ pizza(:plain_red, :pepperoni), pizza(:plain_red, :pepperoni) ], at: "18:10"
    assert_response :unprocessable_content
    assert_equal "Only 1 Pepperoni left. Please update your order", error_message
  end

  test "keeping a topping that was 86'd is fine" do
    order = book_with_credits!([ pizza(:plain_red, :pepperoni) ])
    modifiers(:pepperoni).update!(available: false)

    edit order, [ pizza(:plain_red, :pepperoni) ], at: "18:10"
    assert_response :success
    assert_equal [ "Plain Red Pizza + Pepperoni" ], order.reload.order_items.order(:id).map(&:display_name)
    assert_equal slot("18:10"), order.pickup_slot_at

    edit order, [ pizza(:sweet_spicy) ], at: "18:10"
    assert_response :success
    assert_equal [ "Sweet & Spicy Pizza" ], order.reload.order_items.order(:id).map(&:display_name)
  end

  # Codex review on #501: the exemption for an 86'd topping let an edit put
  # it on more pies, and an unlimited topping skipped every other check.
  test "an 86'd topping can stay on the pies that had it, not go on more" do
    order = book_with_credits!([ pizza(:plain_red, :basil) ])
    modifiers(:basil).update!(available: false)

    edit order, [ pizza(:plain_red, :basil, quantity: 2) ], at: "18:10"
    assert_response :unprocessable_content
    assert_equal "Extra basil is out tonight. Please remove it", error_message
    assert_equal 1, order.reload.order_items.sole.quantity

    edit order, [ pizza(:plain_red, :basil), pizza(:plain_red) ], at: "18:10"
    assert_response :success, "the one basil pie stays; the new pie goes without"
  end

  test "a pizza switched off for the night can stay on the order, not grow" do
    order = book_with_credits!([ pizza(:plain_red) ])
    menu_items(:pizza_plain_red).update!(available: false)

    edit order, [ pizza(:plain_red, quantity: 2) ], at: "18:10"
    assert_response :unprocessable_content
    assert_equal "Plain Red Pizza is off the menu tonight. Please remove it", error_message

    edit order, [ pizza(:plain_red), pizza(:plain_red, :pepperoni) ], at: "18:10"
    assert_response :unprocessable_content, "two lines of it are two pies"
    assert_equal "Plain Red Pizza is off the menu tonight. Please remove it", error_message

    edit order, [ pizza(:plain_red, :pepperoni) ], at: "18:10"
    assert_response :success, "the same pie, a new time and a topping"
  end

  test "changes that cost more credits than the member has are refused" do
    order = book_with_credits!([ pizza(:plain_red) ], credits: 6)
    assert_equal 2, @jess.credits

    edit order, [ pizza(:plain_red), pizza(:plain_red) ]
    assert_response :unprocessable_content
    assert_match "These changes take 8 credits and you have 6", error_message
    assert_equal 1, order.reload.order_items.count

    edit order, [ pizza(:plain_red, :pepperoni) ]
    assert_response :success, "5 credits fit 2 + the 4 the order holds"
    assert_equal 1, @jess.reload.credits
  end

  test "after the pickup day closes members can't change an order, admins can" do
    order = book_with_credits!([ pizza(:plain_red) ])
    travel_to Time.zone.parse("2026-12-10 16:01")

    get "/pizza.json"
    refute JSON.parse(response.body)["myOrders"].sole["editable"]
    edit order, [ pizza(:sweet_spicy) ]
    assert_response :unprocessable_content
    assert_match "closed", error_message
    put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    assert_response :unprocessable_content
    assert order.reload.persisted?

    sign_in users(:kyle)
    edit order, [ pizza(:sweet_spicy) ]
    assert_response :success
    assert_equal [ "Sweet & Spicy Pizza" ], order.reload.order_items.map(&:display_name)
  end

  test "on a two-night menu, an order closes with its own night" do
    saturday = @menu.pickup_days.create!(
      pickup_at: Time.zone.parse("2026-12-12 17:00"), pickup_end_at: Time.zone.parse("2026-12-12 18:00"),
      order_deadline_at: Time.zone.parse("2026-12-12 15:00"), slot_minutes: 10, slot_capacity: 2
    )
    thursday_order = book_with_credits!([ pizza(:plain_red) ])
    travel_to Time.zone.parse("2026-12-11 09:00")

    put "/orders/#{thursday_order.id}.json", params: {
      cart: [ pizza(:plain_red).merge(pickup_day_id: saturday.id) ],
      pickup_slot_at: Time.zone.parse("2026-12-12 17:00").iso8601
    }, as: :json
    assert_response :unprocessable_content
    assert_equal "Ordering for #{@day.long_name} has closed, so this order can't be changed. " \
                 "Email us at #{Setting.shop.email_reply_to}.", error_message
  end

  test "someone else's order can't be changed" do
    order = someone_books!([ pizza(:plain_red) ], at: "18:10")
    sign_in @jess
    edit order, [ pizza(:sweet_spicy) ], at: "18:10"
    assert_response :unauthorized
  end

  test "cancelling a credit order gives the credits back" do
    order = book_with_credits!([ pizza(:plain_red) ], credits: 8)
    assert_equal 4, @jess.credits

    put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    assert_response :success
    json = JSON.parse(response.body)
    validate_json_schema :preorder, response.body
    assert_equal order.id, json["cancelledOrderId"]
    assert_empty json["myOrders"]
    refute Order.exists?(order.id)
    assert_equal 8, @jess.reload.credits
  end

  test "a card order can change as long as the total doesn't go up" do
    order = book_with_card!([ pizza(:plain_red, :pepperoni) ])
    assert_equal 33, order.stripe_charge_amount

    edit order, [ pizza(:sweet_spicy) ], at: "18:20"
    assert_response :success, "$30 is less than the $33 paid"
    assert_equal slot("18:20"), order.reload.pickup_slot_at

    edit order, [ pizza(:plain_red, :pepperoni) ], at: "18:20"
    assert_response :success, "back to $33"

    edit order, [ pizza(:plain_red, :pepperoni), pizza(:sweet_spicy) ], at: "18:20"
    assert_response :unprocessable_content
    assert_equal "This would cost more than you paid. Email us at #{Setting.shop.email_reply_to} to add to a card order.", error_message
    assert_equal 1, order.reload.order_items.count
  end

  test "a card order keeps what was paid for a pie when prices rise" do
    order = book_with_card!([ pizza(:plain_red, :pepperoni) ])
    items(:plain_red).update!(price: 35)

    edit order, [ pizza(:plain_red, :pepperoni) ], at: "18:40"
    assert_response :success
    assert_equal 33, order.reload.retail_price
  end

  test "a card order can't be cancelled here" do
    order = book_with_card!([ pizza(:plain_red) ])
    get "/pizza.json"
    mine = JSON.parse(response.body)["myOrders"].sole
    assert mine["editable"]
    refute mine["cancellable"]

    put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    assert_response :unprocessable_content
    assert_equal "To cancel a card order, email us at #{Setting.shop.email_reply_to}.", error_message
    assert Order.exists?(order.id)
  end

  test "Tonight tags an order changed after it was placed" do
    order = book_with_credits!([ pizza(:plain_red) ])
    travel 5.minutes
    edit order, [ pizza(:sweet_spicy) ], at: "18:10"
    assert_response :success
    assert order.reload.edited?

    travel_to Time.zone.parse("2026-12-10 17:00")
    sign_in users(:kyle)
    get "/admin/pizza/tonight"
    assert_select "#order-#{order.id} [data-testid=pk-edited]", text: "Edited"
    assert_select "#order-#{order.id} .pk-small", text: "Sweet & Spicy Pizza"
  end
end
