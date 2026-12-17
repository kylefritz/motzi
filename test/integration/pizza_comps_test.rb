require "test_helper"

# Pizza on the house. A member with users.free_pizza (Kyle) comps their own
# order on the Pizza tab; the kitchen comps an order for anyone, someone who's
# ordered before or someone new, with or without an email. Comps are $0
# orders in the customer's account, spend no credits, and stay out of the
# chef's sales and payout. A customer comped without an email gets a
# placeholder account that never gets mail, and their orders move to them
# once they give an email.
class PizzaCompsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu) # Thu 12/10: deadline 4pm, pickup 6:00–8:30, 10-minute times of 2
    email_pizza_week_menu!
    menus(:week2).make_current!
    Setting.preorders_public = true
    travel_to Time.zone.parse("2026-12-09 10:00")
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
    @jess = users(:jess)
    @jess.update!(phone: "410-555-0199")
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

  def kitchen_comp!(slot_at: slot, pies: { "0" => { item_id: items(:plain_red).id } }, **who)
    post pizza_kitchen_week_comps_path(@menu),
         params: { slot: "#{@day.id}@#{slot_at.iso8601}", pies: pies, comments: "trade" }.merge(who)
  end

  # --- a member with free pizza, on the Pizza tab ---

  test "a member with free pizza places an order on the house" do
    @jess.update!(free_pizza: true)
    sign_in @jess

    assert_difference -> { Order.count } => 1 do
      post "/orders.json", params: { menu_id: @menu.id, cart: [ pie, pie(:sweet_spicy) ],
                                     pickup_slot_at: slot.iso8601, pay_with: "comp" }, as: :json
    end
    assert_response :success

    order = Order.last
    assert order.comped?
    assert_equal @jess, order.user, "it's in their account"
    assert_equal @jess, order.comped_by
    assert_equal 0, order.stripe_charge_amount
    assert_nil order.stripe_payment_intent_id
    assert_equal 0, order.credits_used, "a comp spends no credits"
    assert_equal "comp", JSON.parse(response.body).dig("placedOrder", "paidWith")
    assert_equal "On the house", order.payment_summary
  end

  test "pay_with comp is refused without free pizza" do
    sign_in @jess
    assert_no_difference -> { Order.count } do
      post "/orders.json", params: { menu_id: @menu.id, cart: [ pie ], pickup_slot_at: slot.iso8601, pay_with: "comp" },
                           as: :json
    end
    assert_response :unprocessable_entity
    assert_match(/on the house/i, JSON.parse(response.body)["message"])
  end

  test "the Pizza tab tells a free-pizza member it's on the house" do
    @jess.update!(free_pizza: true)
    sign_in @jess
    get "/pizza.json", params: { menu_id: @menu.id }
    assert JSON.parse(response.body).dig("member", "freePizza")
  end

  test "a free-pizza member may add to and cancel their comp" do
    @jess.update!(free_pizza: true)
    sign_in @jess
    post "/orders.json", params: { menu_id: @menu.id, cart: [ pie ], pickup_slot_at: slot.iso8601, pay_with: "comp" },
                         as: :json
    order = Order.last

    put "/orders/#{order.id}.json", params: { cart: [ pie, pie(:sweet_spicy) ], pickup_slot_at: slot.iso8601 }, as: :json
    assert_response :success
    assert_equal 2, order.reload.order_items.sum(:quantity), "a comp can grow; there's nothing it was paid"
    assert order.comped?

    assert_difference -> { Order.count }, -1 do
      put "/orders/#{order.id}.json", params: { cart: [] }, as: :json
    end
    assert_response :success
  end

  # --- accounting ---

  test "comps stay out of sales and the payout" do
    @jess.update!(free_pizza: true)
    sign_in @jess
    post "/orders.json", params: { menu_id: @menu.id, cart: [ pie ], pickup_slot_at: slot.iso8601, pay_with: "comp" },
                         as: :json
    a = PizzaKitchen.accounting(@menu)
    assert_equal 0, a.sales
    assert_equal 0, a.payout
    assert_equal 1, a.comp_pies
    assert_equal 1, a.comp_orders
    assert_equal items(:plain_red).price, a.comp_value

    sign_in @chef
    get pizza_kitchen_accounting_path(week: @menu.id)
    assert_select "#comps", text: /On the house: 1 pie in 1 comped order/
  end

  # Ask Kyle #3: say whose each comp was and who put it on the house.
  test "accounting lists each comp with who it was for and who comped it" do
    @jess.update!(free_pizza: true)
    sign_in @jess
    post "/orders.json", params: { menu_id: @menu.id, cart: [ pie ], pickup_slot_at: slot.iso8601, pay_with: "comp" },
                         as: :json
    own = Order.last

    sign_in @chef
    kitchen_comp!(slot_at: slot("18:30"), first_name: "Pat", last_name: "Neighbor",
                  pies: { "0" => { item_id: items(:plain_red).id }, "1" => { item_id: items(:sweet_spicy).id } })
    kitchen = Order.last

    comps = PizzaKitchen.accounting(@menu).comps
    assert_equal [ own, kitchen ], comps.map(&:order)
    assert_equal [ "Jess S.", nil, 1 ], [ comps[0].name, comps[0].by, comps[0].pies ]
    assert_equal [ "Pat N.", "Ezra O.", 2 ], [ comps[1].name, comps[1].by, comps[1].pies ]
    assert_equal items(:plain_red).price + items(:sweet_spicy).price, comps[1].value

    get pizza_kitchen_accounting_path(week: @menu.id)
    assert_select "#comp-#{own.id}", text: /Jess S\. · Thu 12\/10 · 1 pie\s+their free pizza/
    assert_select "#comp-#{kitchen.id}", text: /Pat N\. · Thu 12\/10 · 2 pies\s+comped by Ezra O\./
  end

  # --- the kitchen ---

  test "the kitchen comps an order for someone who's ordered before" do
    sign_in @chef
    get new_pizza_kitchen_week_comp_path(@menu, q: "jess")
    assert_response :success
    assert_select "#comp-matches a", text: @jess.name

    perform_enqueued_jobs do
      assert_difference -> { Order.count } => 1, -> { User.count } => 0 do
        kitchen_comp!(user_id: @jess.id)
      end
    end
    order = Order.last
    assert order.comped?
    assert_equal @jess, order.user
    assert_equal @chef, order.comped_by
    assert_equal slot, order.pickup_slot_at
    assert order.kitchen_seen_at, "the kitchen's own order isn't NEW"
    assert_equal "trade", order.comments
    assert_redirected_to pizza_kitchen_tonight_path(day: @day.id, anchor: "order-#{order.id}")
    assert_includes ActionMailer::Base.deliveries.map(&:to).flatten, @jess.email

    follow_redirect!
    assert_select "#order-#{order.id}", text: /On the house \(comped by Ezra O\.\)/
  end

  test "the kitchen comps a new customer with an email" do
    sign_in @chef
    assert_difference -> { User.count } => 1 do
      kitchen_comp!(first_name: "Sam", last_name: "Baker", email: "Sam@Example.com", phone: "410-555-0123")
    end
    user = Order.last.user
    assert_equal "sam@example.com", user.email
    assert_not user.no_email?
  end

  test "a new customer whose email is a member's is that member" do
    sign_in @chef
    assert_no_difference -> { User.count } do
      kitchen_comp!(first_name: "Jess", email: @jess.email)
    end
    assert_equal @jess, Order.last.user
  end

  test "a new customer without an email gets a placeholder account, the same one next time, and no mail" do
    sign_in @chef
    perform_enqueued_jobs do
      assert_difference -> { User.count } => 1 do
        kitchen_comp!(first_name: "Pat", last_name: "Trade", phone: "(410) 555-0177")
      end
    end
    pat = Order.last.user
    assert pat.no_email?
    assert_not pat.receive_day_of_reminder
    assert_empty ActionMailer::Base.deliveries, "nothing goes to a placeholder address"
    assert_match(/No email on file/, flash[:notice])

    assert_no_difference -> { User.count } do
      kitchen_comp!(slot_at: slot("18:10"), first_name: "Pat", phone: "1-410-555-0177")
    end
    assert_equal pat, Order.last.user, "the same phone is the same customer"
    assert_equal 2, pat.orders.count
  end

  test "comps may go over a time's limit, but toppings must be allowed" do
    sign_in @chef
    two = { "0" => { item_id: items(:plain_red).id }, "1" => { item_id: items(:plain_red).id },
            "2" => { item_id: items(:sweet_spicy).id } }
    assert_difference -> { Order.count } => 1 do
      kitchen_comp!(user_id: @jess.id, pies: two)
    end
    assert_equal 3, Order.last.order_items.sum(:quantity), "past max_per_order and the time's 2"

    assert_no_difference -> { Order.count } do
      kitchen_comp!(user_id: @jess.id, pies: { "0" => { item_id: items(:sweet_spicy).id,
                                                        modifier_ids: [ modifiers(:pepperoni).id ] } })
    end
    assert_match(/can't have Pepperoni/, flash[:alert])
  end

  test "a failed comp doesn't leave a new customer behind" do
    sign_in @chef
    assert_no_difference -> { User.count } do
      kitchen_comp!(first_name: "Nobody", pies: {})
    end
    assert_match(/Pick at least one pizza/, flash[:alert])
  end

  test "Tonight has the Comp an order button" do
    sign_in @chef
    get pizza_kitchen_tonight_path(day: @day.id)
    assert_select "a#comp-order-link[href=?]", new_pizza_kitchen_week_comp_path(@menu, day_id: @day.id)
  end

  # --- giving a no-email customer their email ---

  test "adding a new email gives the placeholder account that email" do
    sign_in @chef
    kitchen_comp!(first_name: "Pat", phone: "410-555-0177")
    order = Order.last
    pat = order.user

    get pizza_kitchen_tonight_path(day: @day.id)
    assert_select "#email-#{order.id}-details"

    patch pizza_kitchen_order_email_path(order, day_id: @day.id), params: { email: "Pat@Example.com" }
    assert_equal "pat@example.com", pat.reload.email
    assert_equal pat, order.reload.user
    assert pat.receive_day_of_reminder
  end

  test "adding a member's email moves the orders to that member" do
    sign_in @chef
    kitchen_comp!(first_name: "Jess", phone: "410-555-0177")
    kitchen_comp!(slot_at: slot("18:10"), first_name: "Jess", phone: "410-555-0177")
    placeholder = Order.last.user
    orders = placeholder.orders.to_a

    assert_difference -> { User.count }, -1 do
      patch pizza_kitchen_order_email_path(orders.first, day_id: @day.id), params: { email: @jess.email }
    end
    assert_equal [ @jess ], orders.map { |o| o.reload.user }.uniq
    assert_match(/moved to their Motzi account/, flash[:notice])
  end

  test "a member's email can't be changed from the kitchen" do
    sign_in @chef
    kitchen_comp!(user_id: @jess.id)
    email = @jess.email
    patch pizza_kitchen_order_email_path(Order.last, day_id: @day.id), params: { email: "other@example.com" }
    assert_equal email, @jess.reload.email
    assert_match(/already has an email/, flash[:alert])
  end

  test "a member without kitchen access can't comp" do
    sign_in @jess
    kitchen_comp!(user_id: @jess.id)
    assert_not Order.exists?(comped: true)
  end
end
