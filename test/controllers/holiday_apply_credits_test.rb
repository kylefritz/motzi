require "test_helper"

# "Apply credits" at holiday checkout: a member's credits pay for the
# subscriber items, the card for the rest, in one order. Maya: "For the holiday
# menu — the subscriber items are still not showing credits as a payment
# option". Holiday menus had been card-only since #304.
class HolidayApplyCreditsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include StripeStubs

  setup do
    menus(:week2).make_current!
    @menu = Menu.create!(name: "Holiday Orders", week_id: "26w51", menu_type: "holiday", subscriber_note: "")
    @day = @menu.pickup_days.create!(pickup_at: 3.days.from_now, order_deadline_at: 2.days.from_now)
    # subscriber breads: credits pay for these
    @bread = add_item("Holiday Classic", price: 8, credits: 1, subscriber: true)
    @double = add_item("Holiday Double", price: 15, credits: 2, subscriber: true)
    # a holiday special: card only, a fixed price
    @special = add_item("Gingerbread", price: 15, credits: 1, subscriber: false)
    @menu.open_for_orders!

    @member = User.create!(first_name: "Holly", last_name: "Member", email: "holly@motzi.test")
    @member.credit_items.create!(quantity: 3, memo: "test credits")
  end

  test "mixed: credits pay for the subscriber breads and the card for the special" do
    stub_payment_intent_create
    sign_in @member

    assert_ordered do
      assert_email_sent do
        place(cart: [ line(@bread, 2), line(@special, 1) ], credits_applied: 2, price: 15)
      end
    end
    assert_response :success

    order = Order.last
    assert_equal BigDecimal("15"), order.stripe_charge_amount
    assert_equal 2, order.credits_used
    assert order.mixed_payment?
    bread_line = order.order_items.find_by(item: @bread)
    assert bread_line.paid_with_credits
    assert_equal 2, bread_line.quantity
    refute order.order_items.find_by(item: @special).paid_with_credits

    # the card is charged for the special only
    assert_requested(:post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL) { |req| Rack::Utils.parse_nested_query(req.body)["amount"] == "1500" }
    assert_equal 1, @member.credits
    assert_equal @member.credits, @member.credit_ledger.last.balance, "ledger matches the balance query"

    json = JSON.parse(response.body)
    assert_equal order.id, json.dig("holidayOrder", "id")
    assert_equal 2, json.dig("holidayOrder", "creditsUsed")
    assert_equal 15.0, json.dig("holidayOrder", "stripeChargeAmount")
    validate_json_schema :menu, json

    mail = ActionMailer::Base.deliveries.last
    assert_match "Credits applied: 2 credits", mail.text_part.body.to_s
    assert_match "On your card: $15.00", mail.text_part.body.to_s
    assert_equal "2 credits + $15.00 on card", order.payment_summary
  end

  test "all credits: no card charge, and it's a plain credit order" do
    sign_in @member

    assert_ordered do
      place(cart: [ line(@bread, 1), line(@double, 1) ], credits_applied: 3, price: 0)
    end
    assert_response :success
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL

    order = Order.last
    assert_nil order.stripe_charge_amount
    assert_equal 3, order.credits_used
    assert order.order_items.all?(&:paid_with_credits)
    assert_equal 0, @member.credits
    assert_equal "3 credits", order.payment_summary
  end

  test "a member who came by their email link (?uid=, not signed in) can apply credits" do
    assert_ordered do
      place(cart: [ line(@bread, 1) ], credits_applied: 1, price: 0, uid: @member.hashid)
    end
    assert_response :success
    assert_equal @member, Order.last.user
    assert_equal 2, @member.credits
  end

  test "short balance: credits cover what they can, the card the rest" do
    @member.credit_items.create!(quantity: -2, memo: "down to 1")
    stub_payment_intent_create
    sign_in @member

    # 1 credit: one Classic. The other two Classics and the 2-credit Double
    # go on the card ($16 + $15)
    assert_ordered do
      place(cart: [ line(@double, 1), line(@bread, 3) ], credits_applied: 1, price: 31)
    end
    assert_response :success

    order = Order.last
    lines = order.order_items.order(:id).map { |oi| [ oi.item_id, oi.quantity, oi.paid_with_credits ] }
    assert_equal [ [ @double.id, 1, false ], [ @bread.id, 1, true ], [ @bread.id, 2, false ] ], lines
    assert_equal BigDecimal("31"), order.stripe_charge_amount
    assert_requested(:post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL) { |req| Rack::Utils.parse_nested_query(req.body)["amount"] == "3100" }
    assert_equal 0, @member.credits
    assert_equal "Thu: 3x Holiday Classic; Holiday Double".sub("Thu", @day.day_abbr), order.item_list, "split lines read as one"
  end

  test "card only: a member who doesn't apply credits keeps them" do
    stub_payment_intent_create
    sign_in @member

    assert_ordered do
      post "/orders.json", params: {
        menu_id: @menu.id, cart: [ line(@bread, 2) ], price: 16, confirmation_token_id: stripe_confirmation_token
      }, as: :json
    end
    assert_response :success

    order = Order.last
    assert_equal BigDecimal("16"), order.stripe_charge_amount
    assert_equal 0, order.credits_used
    refute order.applied_credits?
    assert_equal 3, @member.credits
  end

  test "the card part must cover its fixed-price items" do
    stub_payment_intent_create
    sign_in @member

    refute_ordered do
      place(cart: [ line(@bread, 1), line(@special, 1) ], credits_applied: 1, price: 5)
    end
    assert_response :unprocessable_content
    assert_match "minimum for this order is $15.00", JSON.parse(response.body)["message"]
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL
  end

  test "a split that changed since the page was shown charges nothing" do
    stub_payment_intent_create
    sign_in @member

    refute_ordered do
      place(cart: [ line(@bread, 2), line(@special, 1) ], credits_applied: 3, price: 7)
    end
    assert_response :unprocessable_content
    assert_match "Your credits changed", JSON.parse(response.body)["message"]
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL
    assert_equal 3, @member.credits
  end

  test "credits can't be applied by typing a member's email" do
    stub_payment_intent_create

    refute_ordered do
      place(cart: [ line(@bread, 1) ], credits_applied: 1, price: 0,
            email: @member.email, first_name: "Holly", last_name: "Member", phone: "555-111-2222")
    end
    assert_response :unprocessable_content
    assert_equal "Sign in to use your credits", JSON.parse(response.body)["message"]
    assert_equal 3, @member.credits
  end

  test "nothing to apply: no credits, or nothing credits can pay for" do
    sign_in @member

    refute_ordered do
      place(cart: [ line(@special, 1) ], credits_applied: 0, price: 15)
    end
    assert_response :unprocessable_content
    assert_match "don't have credits to use on this order", JSON.parse(response.body)["message"]
  end

  test "the 3D Secure and webhook path records the credit lines too" do
    stub_payment_intent_create(status: "requires_action")
    sign_in @member

    refute_ordered do
      place(cart: [ line(@bread, 2), line(@special, 1) ], credits_applied: 2, price: 15)
    end
    assert JSON.parse(response.body)["requiresAction"]

    stub_payment_intent_retrieve
    assert_ordered do
      post "/orders.json", params: { menu_id: @menu.id, payment_intent_id: created_payment_intent[:id] }, as: :json
    end
    assert_response :success

    order = Order.last
    assert_equal BigDecimal("15"), order.stripe_charge_amount
    assert_equal 2, order.credits_used
    assert_equal 1, @member.credits
  end

  test "cancelling an all-credits order gives the credits back" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last
    assert_equal 1, @member.credits

    assert_difference "Order.count", -1 do
      put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    end
    assert_response :success
    assert_equal 3, @member.credits
  end

  test "a member can't cancel a mixed order (the card part needs a refund); deleting it gives the credits back" do
    stub_payment_intent_create
    sign_in @member
    place(cart: [ line(@bread, 2), line(@special, 1) ], credits_applied: 2, price: 15)
    order = Order.last

    assert_no_difference "Order.count" do
      put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    end
    assert_response :unprocessable_content
    assert_match "To cancel a card order", JSON.parse(response.body)["message"]
    assert_equal 1, @member.credits

    # staff delete it in admin and refund the card in Stripe, as for any card order
    order.destroy!
    assert_equal 3, @member.credits
  end

  test "editing an all-credits order: taking a loaf off gives its credit back; a card item needs the card" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last

    put "/orders/#{order.id}.json", params: { cart: [ line(@bread, 1) ] }, as: :json
    assert_response :success
    assert_equal 2, @member.credits
    assert order.reload.order_items.all?(&:paid_with_credits)

    # no card sent: nothing changes, and the member is told what it costs
    put "/orders/#{order.id}.json", params: { cart: [ line(@bread, 1), line(@special, 1) ] }, as: :json
    assert_response :unprocessable_content
    assert_match "Your credits don't cover Gingerbread. Pay $15.00 by card to add it", JSON.parse(response.body)["message"]
    assert_equal [ @bread.id ], order.reload.order_items.map(&:item_id)
  end

  # Russell, 12/18: a member placed a Saturday order with credits, then went
  # back to add holiday specials for Wednesday. The edit refused card items
  # and a second holiday order isn't allowed, so she couldn't add them.
  test "editing an all-credits order: the card pays for the specials added, the credits stay on the breads" do
    stub_payment_intent_create
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last

    assert_no_difference "Order.count" do
      assert_email_sent do
        edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15)
      end
    end
    assert_response :success

    order.reload
    assert_equal BigDecimal("15"), order.stripe_charge_amount
    assert order.stripe_payment_intent_id.present?
    assert order.mixed_payment?
    assert_equal 2, order.credits_used
    assert order.order_items.find_by(item: @bread).paid_with_credits
    refute order.order_items.find_by(item: @special).paid_with_credits
    assert_equal 1, @member.credits, "the breads still take the same credits"

    # the card pays for the special only, and the payment names the order
    assert_requested(:post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL) do |req|
      posted = Rack::Utils.parse_nested_query(req.body)
      posted["amount"] == "1500" && posted.dig("metadata", "purchase_order_id") == order.id.to_s
    end

    json = JSON.parse(response.body)
    assert_equal order.id, json.dig("holidayOrder", "id")
    assert_equal 15.0, json.dig("holidayOrder", "stripeChargeAmount")
    validate_json_schema :menu, json
    assert_match "On your card: $15.00", ActionMailer::Base.deliveries.last.text_part.body.to_s

    # now it has a card payment: the card part can't go up again
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 2) ], card_amount: 30)
    assert_response :unprocessable_content
    assert_match "more on your card than you paid", JSON.parse(response.body)["message"]
  end

  test "an edit whose card amount changed since the page was shown charges nothing" do
    stub_payment_intent_create
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last
    WebMock.reset!

    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 8)
    assert_response :unprocessable_content
    assert_match "now come to $15.00 on your card, not $8.00. Nothing was charged", JSON.parse(response.body)["message"]
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL
    assert_nil order.reload.stripe_charge_amount
  end

  test "an edit's card payment after 3D Secure is recorded on the order, and the webhook after it is a no-op" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15, comments: "Wednesday please")
    assert JSON.parse(response.body)["requiresAction"]
    assert_nil order.reload.stripe_charge_amount, "nothing is recorded until the card is authenticated"
    assert_equal [ @bread.id ], order.order_items.map(&:item_id)

    stub_payment_intent_retrieve
    assert_no_difference "Order.count" do
      put "/orders/#{order.id}.json", params: { payment_intent_id: created_payment_intent[:id] }, as: :json
    end
    assert_response :success
    order.reload
    assert_equal BigDecimal("15"), order.stripe_charge_amount
    assert_equal created_payment_intent[:id], order.stripe_payment_intent_id
    assert_equal "Wednesday please", order.comments
    assert_equal 2, order.credits_used
    assert_equal 1, @member.credits

    assert StripeCheckout::Fulfillment.recorded?(created_payment_intent[:id])
    intent = Stripe::PaymentIntent.retrieve(created_payment_intent[:id])
    assert_equal order, StripeCheckout::Fulfillment.record!(intent)
    assert_equal 2, order.reload.order_items.count
  end

  test "the webhook records an edit's card payment when the browser never comes back" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15)
    stub_payment_intent_retrieve

    intent = Stripe::PaymentIntent.retrieve({ id: created_payment_intent[:id], expand: [ "latest_charge" ] })
    assert_no_difference "Order.count" do
      assert_equal order, StripeCheckout::Fulfillment.record!(intent)
    end
    order.reload
    assert_equal BigDecimal("15"), order.stripe_charge_amount
    assert_equal [ @bread.id, @special.id ].sort, order.order_items.map(&:item_id).sort
    assert_equal 1, @member.credits
  end

  test "an edit's payment for an order that has a card payment by then is reported, not recorded" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15)
    stub_payment_intent_retrieve
    order.update!(stripe_charge_amount: 5, stripe_charge_id: "ch_other", stripe_payment_intent_id: "pi_other")

    intent = Stripe::PaymentIntent.retrieve({ id: created_payment_intent[:id], expand: [ "latest_charge" ] })
    reported = []
    subscriber = Class.new { define_method(:report) { |error, **| reported << error.message } }.new
    Rails.error.subscribe(subscriber)
    begin
      assert_nil StripeCheckout::Fulfillment.record!(intent)
    ensure
      Rails.error.unsubscribe(subscriber)
    end
    assert reported.any? { |message| message.include?("already has a card payment") }
    assert_equal [ @bread.id ], order.reload.order_items.map(&:item_id)
  end

  # Codex review on #624: the post-back and the webhook can both pass
  # record!'s lookup before either commits; the one that waited on the lock
  # must get the order back, not report a second charge.
  test "an edit's payment the other path recorded while this one waited returns the order, nothing reported" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15)
    stub_payment_intent_retrieve
    put "/orders/#{order.id}.json", params: { payment_intent_id: created_payment_intent[:id] }, as: :json
    assert_response :success

    # the webhook's lookup ran before the post-back committed
    intent = Stripe::PaymentIntent.retrieve({ id: created_payment_intent[:id], expand: [ "latest_charge" ] })
    metadata = intent.metadata.to_h.transform_keys(&:to_s)
    reported = []
    subscriber = Class.new { define_method(:report) { |error, **| reported << error.message } }.new
    Rails.error.subscribe(subscriber)
    begin
      recorded = StripeCheckout::Fulfillment.record_order_edit!(
        StripeCheckout::Payment.from_intent(intent), metadata, "stripe_webhook"
      )
    ensure
      Rails.error.unsubscribe(subscriber)
    end
    assert_equal order, recorded
    assert_empty reported.grep(/card payment/)
    assert_equal 2, order.reload.order_items.count
  end

  # Codex review on #624: the payment's metadata holds at most 1,500
  # characters of comments; recording the edit from it mustn't cut off the
  # order's full note.
  test "an edit recorded from its payment keeps the order's full comments when they didn't change" do
    sign_in @member
    long_note = "Please leave it on the porch. " * 70
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0, comments: long_note)
    order = Order.last
    assert_equal long_note, order.comments

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15, comments: long_note)
    stub_payment_intent_retrieve
    put "/orders/#{order.id}.json", params: { payment_intent_id: created_payment_intent[:id] }, as: :json
    assert_response :success

    assert_equal BigDecimal("15"), order.reload.stripe_charge_amount
    assert_equal long_note, order.comments
  end

  test "an edit recorded from its payment takes new comments the member wrote" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0, comments: "Saturday")
    order = Order.last

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15, comments: "Wednesday please")
    stub_payment_intent_retrieve
    put "/orders/#{order.id}.json", params: { payment_intent_id: created_payment_intent[:id] }, as: :json
    assert_response :success
    assert_equal "Wednesday please", order.reload.comments
  end

  test "an edit's 3D Secure post-back must be for that order" do
    sign_in @member
    place(cart: [ line(@bread, 2) ], credits_applied: 2, price: 0)
    order = Order.last
    other = Order.create!(menu: menus(:week2), user: @member)

    stub_payment_intent_create(status: "requires_action")
    edit_with_card(order, cart: [ line(@bread, 2), line(@special, 1) ], card_amount: 15)
    stub_payment_intent_retrieve

    put "/orders/#{other.id}.json", params: { payment_intent_id: created_payment_intent[:id] }, as: :json
    assert_response :unprocessable_content
    assert_nil order.reload.stripe_charge_amount
    assert_nil other.reload.stripe_charge_amount
  end

  test "editing a mixed order: the card part can't go up, the credit part is split again" do
    stub_payment_intent_create
    sign_in @member
    place(cart: [ line(@bread, 2), line(@special, 1) ], credits_applied: 2, price: 15)
    order = Order.last

    # one more Classic: the third credit pays for it
    put "/orders/#{order.id}.json", params: { cart: [ line(@bread, 3), line(@special, 1) ] }, as: :json
    assert_response :success
    assert_equal 3, order.reload.credits_used
    assert_equal 0, @member.credits

    # a fourth would need the card
    put "/orders/#{order.id}.json", params: { cart: [ line(@bread, 4), line(@special, 1) ] }, as: :json
    assert_response :unprocessable_content
    assert_match "more on your card than you paid", JSON.parse(response.body)["message"]
    assert_equal 3, order.reload.credits_used
  end

  test "admin shows the split on the order, the member and the menu's sales" do
    stub_payment_intent_create
    sign_in @member
    place(cart: [ line(@bread, 2), line(@special, 1) ], credits_applied: 2, price: 15)
    order = Order.last
    sign_out @member
    sign_in users(:kyle)

    get "/admin/orders/#{order.id}"
    assert_response :success
    assert_match "2 credits + $15.00 on card", response.body
    assert_match "paid with 2 credits", response.body

    get "/admin/orders?q[menu_id_eq]=#{@menu.id}"
    assert_response :success
    assert_match "+ 2 cr", response.body

    get "/admin/users/#{@member.id}"
    assert_response :success
    assert_match "rest paid by card ($15.00)", response.body
    assert_match(/id="credit-balance"[^>]*>1</, response.body)

    get "/admin/menus/#{@menu.id}"
    assert_response :success
    assert_match "Paid with credits (2 credits)", response.body
  end

  test "weekly menus ignore apply_credits" do
    sign_in @member
    menu_item = menus(:week2).menu_items.includes(:item, menu_item_pickup_days: :pickup_day).find { |mi| mi.menu_item_pickup_days.any? }
    day = menu_item.menu_item_pickup_days.first.pickup_day

    travel_to(earliest_deadline(menus(:week2)) - 2.hours) do
      post "/orders.json", params: {
        cart: [ { item_id: menu_item.item_id, quantity: 1, pickup_day_id: day.id } ], apply_credits: true, credits_applied: 99
      }, as: :json
    end
    assert_response :success
    order = @member.orders.find_by!(menu: menus(:week2))
    assert_nil order.stripe_charge_amount
    refute order.applied_credits?
    assert_equal 3 - menu_item.item.credits, @member.credits
  end

  private

  def add_item(name, price:, credits:, subscriber:)
    item = Item.create!(name: name, description: name, price: price, credits: credits)
    menu_item = @menu.menu_items.create!(item: item, subscriber: subscriber, marketplace: true, pay_what_you_can: subscriber)
    menu_item.menu_item_pickup_days.create!(pickup_day: @day)
    item
  end

  def line(item, quantity)
    { item_id: item.id, quantity: quantity, pickup_day_id: @day.id }
  end

  def edit_with_card(order, cart:, card_amount:, **extra)
    put "/orders/#{order.id}.json", params: {
      cart: cart, card_amount: card_amount, confirmation_token_id: stripe_confirmation_token, **extra
    }, as: :json
  end

  def place(cart:, credits_applied:, price:, **extra)
    post "/orders.json", params: {
      menu_id: @menu.id, cart: cart, apply_credits: true, credits_applied: credits_applied, price: price,
      confirmation_token_id: stripe_confirmation_token, **extra
    }, as: :json
  end
end
