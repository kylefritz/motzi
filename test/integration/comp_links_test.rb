require "test_helper"

# Comp links (CompLink): Ezra (pizza) or the bakery (admins) makes a link with
# a dollar amount, sends it to someone they're trading with, and that person
# claims it with their email and spends it at checkout across orders. On
# pizza it pays for anything; on the bakery's menus only for what Motzi makes
# (the card always pays a maker's fixed-price items). Comp link dollars stay
# out of the pizza chef's sales and payout.
class CompLinksTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu) # Thu 12/10: deadline 4pm, pickup 6:00–8:30, 10-minute times of 2
    email_pizza_week_menu!
    menus(:week2).make_current!
    Setting.preorders_public = true
    travel_to Time.zone.parse("2026-12-09 10:00")
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
    @sam = User.create!(first_name: "Sam", last_name: "Beans", email: "sam@example.com", phone: "410-555-0142")
  end

  def teardown
    Setting.preorders_public = false
    travel_back
  end

  def slot(time = "18:00")
    Time.zone.parse("2026-12-10 #{time}")
  end

  def pie(item = :plain_red, modifier_ids: [])
    { item_id: items(item).id, quantity: 1, pickup_day_id: @day.id, modifier_ids: modifier_ids }
  end

  def link!(amount, kind: "pizza", claimed_by: @sam)
    CompLink.create!(kind: kind, amount: amount, created_by: @chef, claimed_by: claimed_by,
                     claimed_at: (Time.current if claimed_by))
  end

  # Sam on the Pizza tab, by his menu link (?uid=)
  def order_pizza!(cart, price:, comp_applied:, **extra)
    post "/orders.json", params: { uid: @sam.hashid, menu_id: @menu.id, cart: cart, pickup_slot_at: slot.iso8601,
                                   price: price, use_comp: true, comp_applied: comp_applied }.merge(extra), as: :json
  end

  def error_message
    JSON.parse(response.body)["message"]
  end

  # --- making links ---

  test "a pizza chef makes a pizza comp link and gets a link to send" do
    sign_in @chef
    get pizza_kitchen_comp_links_path
    assert_response :success

    assert_difference -> { CompLink.count } => 1 do
      post pizza_kitchen_comp_links_path, params: { comp_link: { amount: "40", recipient_name: "Sam", note: "coffee beans" } }
    end
    link = CompLink.last
    assert_redirected_to pizza_kitchen_comp_link_path(link)
    assert_equal "pizza", link.kind
    assert_equal @chef, link.created_by
    assert_equal BigDecimal("40"), link.amount

    follow_redirect!
    assert_select "#comp-share-url[value=?]", link.url
    assert_select "#comp-share-sms[href*=?]", ERB::Util.url_encode(link.url)
  end

  test "a chef sees and cancels only their own links; a bad amount is refused" do
    other = link!(25, claimed_by: nil).tap { |l| l.update!(created_by: users(:russell)) }
    sign_in @chef

    get pizza_kitchen_comp_link_path(other)
    assert_response :not_found
    sign_in @chef # the 404 didn't keep the session

    post pizza_kitchen_comp_links_path, params: { comp_link: { amount: "0" } }
    assert_response :unprocessable_content

    mine = link!(30, claimed_by: nil)
    post cancel_pizza_kitchen_comp_link_path(mine)
    assert mine.reload.cancelled?
  end

  test "only the kitchen makes pizza links" do
    sign_in users(:jess)
    get pizza_kitchen_comp_links_path
    assert_redirected_to "/"
  end

  test "an admin makes a bakery link in /admin" do
    sign_in users(:russell)
    get new_admin_comp_link_path
    assert_response :success

    post admin_comp_links_path, params: { comp_link: { kind: "bakery", amount: "25", note: "trade for the honey" } }
    link = CompLink.last
    assert_redirected_to admin_comp_link_path(link)
    assert_equal "bakery", link.kind
    assert_equal users(:russell), link.created_by

    get admin_comp_link_path(link)
    assert_response :success
    assert_select "#comp-share-url[value=?]", link.url
    get admin_comp_links_path
    assert_response :success
  end

  # --- claiming ---

  test "someone new claims a link: a guest account, the menu, and an email with their link" do
    link = link!(40, claimed_by: nil)
    get comp_link_path(link.token)
    assert_response :success
    assert_select "h1", /Ezra sent you \$40.00 of pizza/

    assert_difference -> { User.count } => 1 do
      perform_enqueued_jobs do
        post claim_comp_link_path(link.token), params: { first_name: "Dana", last_name: "Roaster", email: "Dana@Example.com" }
      end
    end
    dana = User.find_by!(email: "dana@example.com")
    assert_equal dana, link.reload.claimed_by
    assert_redirected_to current_menu_path(uid: dana.hashid, anchor: "pizza")

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "dana@example.com" ], mail.to
    assert_match "Ezra sent you $40.00 of pizza", mail.subject
    assert_match "Left to spend: $40.00", mail.text_part.body.to_s
    assert_match dana.hashid, mail.text_part.body.to_s

    # back to the link on the same browser: straight to the menu
    get comp_link_path(link.token)
    assert_redirected_to current_menu_path(uid: dana.hashid, anchor: "pizza")
  end

  test "an existing member's email gets the comp, but their menu link only by email" do
    link = link!(25, kind: "bakery", claimed_by: nil)
    jess = users(:jess)

    assert_no_difference -> { User.count } do
      perform_enqueued_jobs do
        post claim_comp_link_path(link.token), params: { first_name: "J", last_name: "S", email: jess.email }
      end
    end
    assert_response :success
    assert_equal jess, link.reload.claimed_by
    refute_includes response.body, jess.hashid, "whoever typed the email doesn't get their menu link"
    assert_select "#comp-link-check-email", /j•••@example.com/
    assert_equal [ jess.email ], ActionMailer::Base.deliveries.last.to

    # someone else opening it later sees it's claimed, and can only resend it to Jess
    reset!
    get comp_link_path(link.token)
    assert_response :success
    assert_select "#comp-link-claimed"
    refute_includes response.body, jess.hashid
    perform_enqueued_jobs { post resend_comp_link_path(link.token) }
    assert_equal [ jess.email ], ActionMailer::Base.deliveries.last.to
  end

  test "a claimed link can't be claimed by someone else" do
    link = link!(40)
    assert_no_difference -> { User.count } do
      post claim_comp_link_path(link.token), params: { first_name: "Eve", last_name: "Else", email: "eve@example.com" }
    end
    assert_redirected_to comp_link_path(link.token)
    assert_equal @sam, link.reload.claimed_by
  end

  test "claiming needs a name and a real email" do
    link = link!(40, claimed_by: nil)
    post claim_comp_link_path(link.token), params: { first_name: "", last_name: "X", email: "x@example.com" }
    assert_response :unprocessable_content
    post claim_comp_link_path(link.token), params: { first_name: "X", last_name: "Y", email: "nope" }
    assert_response :unprocessable_content
    assert_select "#comp-claim-error", /email/
    assert_nil link.reload.claimed_by
  end

  test "a cancelled or unknown link says so" do
    link = link!(40, claimed_by: nil)
    link.cancel!
    get comp_link_path(link.token)
    assert_response :gone
    get comp_link_path("not-a-token")
    assert_response :not_found
  end

  # --- spending on pizza ---

  test "a comp that covers the order: no card at all" do
    link!(80)

    assert_difference -> { Order.count } => 1 do
      order_pizza!([ pie, pie(:sweet_spicy) ], price: 0, comp_applied: 60)
    end
    assert_response :success
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL

    order = Order.last
    assert_equal @sam, order.user
    assert_equal BigDecimal("60"), order.comp_amount
    assert_equal 0, order.stripe_charge_amount
    assert_equal "$60.00 comp", order.payment_summary
    assert_equal BigDecimal("20"), @sam.comp_balance("pizza")
    json = JSON.parse(response.body)
    validate_json_schema :preorder, json
    assert_equal 60.0, json.dig("placedOrder", "compAmount")
    assert_equal 20.0, json.dig("member", "compBalance")
  end

  test "a comp that covers part: the card pays the rest" do
    stub_payment_intent_create
    link!(25)

    order_pizza!([ pie, pie(:sweet_spicy) ], price: 35, comp_applied: 25, confirmation_token_id: stripe_confirmation_token)
    assert_response :success
    assert_requested(:post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL) do |req|
      posted = Rack::Utils.parse_nested_query(req.body)
      posted["amount"] == "3500" && posted["metadata"]["comp_amount"] == "25.0"
    end

    order = Order.last
    assert_equal BigDecimal("25"), order.comp_amount
    assert_equal BigDecimal("35"), order.stripe_charge_amount
    assert_equal "$25.00 comp + $35.00 on card", order.payment_summary
    assert_equal 0, @sam.comp_balance("pizza")
  end

  test "the card can't pay less than what the comp leaves" do
    link!(25)
    assert_no_difference -> { Order.count } do
      order_pizza!([ pie, pie(:sweet_spicy) ], price: 20, comp_applied: 25, confirmation_token_id: stripe_confirmation_token)
    end
    assert_response :unprocessable_content
    assert_match "minimum for this order is $35.00 after your $25.00 comp", error_message
    assert_equal BigDecimal("25"), @sam.comp_balance("pizza")
  end

  test "a comp that changed since the page loaded charges nothing" do
    link!(25)
    assert_no_difference -> { Order.count } do
      order_pizza!([ pie ], price: 0, comp_applied: 30)
    end
    assert_response :unprocessable_content
    assert_match "Your comp changed", error_message
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL
  end

  test "only the member the comp belongs to can spend it" do
    link!(80)
    # a guest typing Sam's email at checkout
    post "/orders.json", params: { menu_id: @menu.id, cart: [ pie ], pickup_slot_at: slot.iso8601, price: 0,
                                   use_comp: true, comp_applied: 30, email: @sam.email, first_name: "S", last_name: "B",
                                   phone: "410-555-0142" }, as: :json
    assert_response :unprocessable_content
    assert_match "comp link", error_message
    assert_equal BigDecimal("80"), @sam.comp_balance("pizza")
  end

  test "a bakery comp doesn't pay for pizza" do
    link!(80, kind: "bakery")
    order_pizza!([ pie ], price: 0, comp_applied: 30)
    assert_response :unprocessable_content
    assert_match "Your comp changed", error_message
  end

  test "after 3D Secure the comp is spent once, whether the browser or the webhook records it" do
    link!(40)
    stub_payment_intent_create(status: "requires_action")
    order_pizza!([ pie, pie(:sweet_spicy) ], price: 20, comp_applied: 40, confirmation_token_id: stripe_confirmation_token)
    assert JSON.parse(response.body)["requiresAction"]
    assert_equal BigDecimal("40"), @sam.comp_balance("pizza"), "nothing spent until the payment goes through"

    stub_payment_intent_retrieve
    assert_difference -> { Order.count } => 1 do
      post "/orders.json", params: { uid: @sam.hashid, payment_intent_id: created_payment_intent[:id] }, as: :json
    end
    assert_response :success
    order = Order.last
    assert_equal BigDecimal("40"), order.comp_amount
    assert_equal BigDecimal("20"), order.stripe_charge_amount

    # the webhook arrives too
    intent = Stripe::PaymentIntent.construct_from(created_payment_intent.merge(status: "succeeded"))
    assert_no_difference -> { Order.count } do
      assert_equal order, StripeCheckout::Fulfillment.record!(intent)
    end
    assert_equal 1, order.comp_redemptions.count
    assert_equal 0, @sam.comp_balance("pizza")
  end

  test "cancelling a pizza order the comp paid for gives the comp back" do
    link!(80)
    order_pizza!([ pie ], price: 0, comp_applied: 30)
    order = Order.last
    assert_equal BigDecimal("50"), @sam.comp_balance("pizza")
    assert JSON.parse(response.body)["myOrders"].first["cancellable"]

    put "/orders/#{order.id}.json", params: { uid: @sam.hashid, cart: [] }, as: :json
    assert_response :success
    refute Order.exists?(order.id)
    assert_equal BigDecimal("80"), @sam.comp_balance("pizza")
  end

  test "a comp order may be changed up to what the card and the comp paid" do
    stub_payment_intent_create
    link!(20)
    order_pizza!([ pie ], price: 10, comp_applied: 20, confirmation_token_id: stripe_confirmation_token)
    order = Order.last

    # the same pie, another topping-free pizza at the same price: fine
    put "/orders/#{order.id}.json", params: { uid: @sam.hashid, cart: [ pie(:sweet_spicy) ], pickup_slot_at: slot.iso8601 },
                                    as: :json
    assert_response :success

    put "/orders/#{order.id}.json", params: { uid: @sam.hashid, cart: [ pie, pie(:sweet_spicy) ], pickup_slot_at: slot.iso8601 },
                                    as: :json
    assert_response :unprocessable_content
    assert_match "cost more than you paid", error_message
  end

  # --- spending on the bakery's menus ---

  # while the weekly menu (week2) takes orders
  def open_weekly_menu!
    travel_back
    travel_to(Menu.current.earliest_deadline - 2.hours)
  end

  test "a bakery comp pays for Motzi's bread, and the card for a maker's fixed-price item" do
    open_weekly_menu!
    stub_payment_intent_create
    menu_items(:w2_donut).update!(pay_what_you_can: false) # a maker's: $6, fixed
    link!(25, kind: "bakery")
    thursday = pickup_days(:w2_d1_thurs)
    cart = [ { item_id: items(:classic).id, quantity: 2, pickup_day_id: thursday.id },
             { item_id: items(:donuts).id, quantity: 1, pickup_day_id: thursday.id } ]
    MenuItemPickupDay.find_or_create_by!(menu_item: menu_items(:w2_donut), pickup_day: thursday)
    MenuItemPickupDay.find_or_create_by!(menu_item: menu_items(:w2_classic), pickup_day: thursday)

    # the comp can't pay for the donuts: $5.99 on the card is too little
    post "/orders.json", params: { uid: @sam.hashid, cart: cart, price: 5.99, use_comp: true, comp_applied: 10,
                                   confirmation_token_id: stripe_confirmation_token }, as: :json
    assert_response :unprocessable_content
    assert_match "minimum for this order is $6.00", error_message

    perform_enqueued_jobs do
      post "/orders.json", params: { uid: @sam.hashid, cart: cart, price: 6, use_comp: true, comp_applied: 10,
                                     confirmation_token_id: stripe_confirmation_token }, as: :json
    end
    assert_response :success
    order = Order.last
    assert_equal menus(:week2), order.menu
    assert_equal BigDecimal("10"), order.comp_amount
    assert_equal BigDecimal("6"), order.stripe_charge_amount
    assert_equal BigDecimal("15"), @sam.comp_balance("bakery")
    json = JSON.parse(response.body)
    validate_json_schema :menu, json
    assert_equal 10.0, json.dig("order", "compAmount")
    assert_equal 15.0, json.dig("user", "compBalance")

    mail = ActionMailer::Base.deliveries.last
    assert_match "Comp applied: $10.00", mail.text_part.body.to_s
    assert_match "On your card: $6.00", mail.text_part.body.to_s
  end

  test "a bakery comp that covers everything: a $0 order the member may cancel" do
    open_weekly_menu!
    link!(25, kind: "bakery")
    thursday = pickup_days(:w2_d1_thurs)
    MenuItemPickupDay.find_or_create_by!(menu_item: menu_items(:w2_classic), pickup_day: thursday)
    cart = [ { item_id: items(:classic).id, quantity: 2, pickup_day_id: thursday.id } ]

    post "/orders.json", params: { uid: @sam.hashid, cart: cart, price: 0, use_comp: true, comp_applied: 10 }, as: :json
    assert_response :success
    order = Order.last
    assert order.comp_link_only?
    assert_not_requested :post, StripeStubs::STRIPE_PAYMENT_INTENTS_URL

    put "/orders/#{order.id}.json", params: { uid: @sam.hashid, cart: [] }, as: :json
    assert_response :success
    refute Order.exists?(order.id)
    assert_equal BigDecimal("25"), @sam.comp_balance("bakery")
  end

  test "holiday checkout: credits first, then the comp on Motzi's items, then the card for the rest" do
    stub_payment_intent_create
    holiday = Menu.create!(name: "Holiday Orders", week_id: "26w51", menu_type: "holiday", subscriber_note: "")
    day = holiday.pickup_days.create!(pickup_at: 3.days.from_now, order_deadline_at: 2.days.from_now)
    add = lambda do |name, price, credits, motzi|
      item = Item.create!(name: name, description: name, price: price, credits: credits)
      holiday.menu_items.create!(item: item, subscriber: motzi, marketplace: true, pay_what_you_can: motzi)
             .menu_item_pickup_days.create!(pickup_day: day)
      item
    end
    bread = add.call("Holiday Classic", 8, 1, true)
    stollen = add.call("Stollen", 20, 0, true)         # Motzi's, no credit price
    honey = add.call("Neighbor's Honey", 12, 0, false) # a maker's, fixed
    holiday.open_for_orders!
    @sam.credit_items.create!(quantity: 1, memo: "test")
    link!(30, kind: "bakery")
    cart = [ bread, stollen, honey ].map { |item| { item_id: item.id, quantity: 1, pickup_day_id: day.id } }

    # 1 credit pays the bread; the comp pays the $20 stollen; the card the $12 honey
    post "/orders.json", params: { uid: @sam.hashid, menu_id: holiday.id, cart: cart, apply_credits: true,
                                   credits_applied: 1, price: 12, use_comp: true, comp_applied: 20,
                                   confirmation_token_id: stripe_confirmation_token }, as: :json
    assert_response :success
    order = Order.last
    assert_equal 1, order.credits_used
    assert_equal BigDecimal("20"), order.comp_amount
    assert_equal BigDecimal("12"), order.stripe_charge_amount
    assert_equal "1 credit + $20.00 comp + $12.00 on card", order.payment_summary
    assert_equal BigDecimal("10"), @sam.comp_balance("bakery")
  end

  # --- accounting ---

  test "comp link dollars aren't the chef's sales" do
    stub_payment_intent_create
    link!(25)
    order_pizza!([ pie, pie(:sweet_spicy) ], price: 35, comp_applied: 25, confirmation_token_id: stripe_confirmation_token)
    assert_response :success

    a = PizzaKitchen.accounting(@menu)
    assert_equal BigDecimal("25"), a.comp_link_value
    assert_equal 1, a.comp_link_orders
    paid_elsewhere = Order.where(menu: @menu).where.not(id: Order.last.id).sum { |o| o.retail_price }
    assert_equal paid_elsewhere + BigDecimal("35"), a.sales, "only the card's $35 of this order is a sale"

    sign_in @chef
    get pizza_kitchen_accounting_path(week: @menu.id)
    assert_response :success
    assert_select "#comp-link-deduction", /\$25.00/
    assert_select "#comp-link-accounting", /Comp links paid \$25.00 of 1 order/
  end

  test "the member's admin page shows what comp they have left" do
    link!(40)
    link!(15, kind: "bakery")
    sign_in users(:russell)
    get admin_user_path(@sam)
    assert_select "#comp-balance", /\$55.00/
  end
end
