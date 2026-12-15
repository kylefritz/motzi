require "test_helper"

class OrdersControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  def setup
    menus(:week2).make_current!
  end

  test "hashid_user can create order" do
    before_deadline do
      assert_order_placed users(:ljf).hashid
    end
    order = Order.last
    order_items = order.order_items
    assert_equal 1, order_items.size
  end

  test "order day1 vs day2" do
    before_deadline do
      post "/orders.json", params: different_order_attrs(users(:ljf).hashid), as: :json
    end
    assert_success_and_validate

    order = Order.last
    order_items = order.order_items
    assert_equal 3, order_items.size

    day1, day2 = order_items
    refute_equal day1.pickup_day_id, day2.pickup_day_id
    refute_nil day1.pickup_day_id
  end

  test "hashid_user cant place empty order" do
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = []
    before_deadline do
      refute_ordered do
        post "/orders.json", params: order, as: :json
      end
    end
    assert_order_error "Add an item to your cart"
  end

  test "hashid_user can pay_it_forward" do
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [
      { item_id: Item::PAY_IT_FORWARD_ID, quantity: 1 }
    ]
    before_deadline do
      assert_ordered do
        post "/orders.json", params: order, as: :json
      end
    end
    assert_success_and_validate
    assert Order.last.present?
  end

  test "hashid_user cant order past deadline" do
    after_deadline do
      refute_order_placed users(:ljf).hashid
    end
    assert_order_error "ordering for this menu is closed"
  end

  test "hashid_user can update their own order" do
    before_deadline do
      assert_order_placed users(:ljf).hashid

      put_order current_order_of(users(:ljf)).id, different_order_attrs(users(:ljf).hashid)
    end
    assert_success_and_validate
  end

  test "hashid_user cannot update someone else's order" do
    before_deadline do
      assert_order_placed users(:ljf).hashid
      order = current_order_of(users(:ljf))
      order.update(user: users(:jess))

      put_order order.id, different_order_attrs(users(:ljf).hashid)
    end
    assert_response :unauthorized
  end

  test "a visitor with no uid or session cannot update an order" do
    before_deadline do
      assert_order_placed users(:ljf).hashid
      order = current_order_of(users(:ljf))

      put_order order.id, different_order_attrs(nil)
    end
    assert_response :unauthorized
  end

  test "hashid_user cannot update their own order past deadline" do
    before_deadline do
      assert_order_placed users(:ljf).hashid
    end

    after_deadline do
      put_order current_order_of(users(:ljf)).id, different_order_attrs(users(:ljf).hashid)
    end
    assert_response :unprocessable_content
  end

  test "emptying the cart cancels the order and gives the credits back" do
    user = users(:ljf)
    before_deadline do
      credits_before = user.credits
      assert_order_placed user.hashid
      assert_operator user.credits, :<, credits_before
      order = current_order_of(user)

      assert_difference "Order.count", -1 do
        put_order order.id, { uid: user.hashid, cart: [] }
      end
      assert_response :success
      json = JSON.parse(response.body)
      validate_json_schema :menu, json
      assert_nil json["order"]
      refute Order.exists?(order.id)
      assert_equal credits_before, user.credits
    end
  end

  test "a card order can't be cancelled by emptying the cart" do
    user = users(:ljf)
    before_deadline do
      assert_order_placed user.hashid
      order = current_order_of(user)
      order.update!(stripe_charge_amount: 8)

      assert_no_difference "Order.count" do
        put_order order.id, { uid: user.hashid, cart: [] }
      end
    end
    assert_order_error "To cancel a card order, email us at #{Setting.shop.email_reply_to}."
  end

  test "an order with a day whose ordering has closed can't be cancelled" do
    user = users(:ljf)
    menu = Menu.current
    first_day = menu.pickup_days.min_by(&:order_deadline_at)
    assert_operator first_day.order_deadline_at, :<, menu.latest_deadline,
      "needs a current menu whose pickup days close at different times"

    order = nil
    before_deadline do
      post "/orders.json", params: { uid: user.hashid, cart: [ { item_id: menu.items.first.id, pickup_day_id: first_day.id } ] }, as: :json
      assert_success_and_validate
      order = current_order_of(user)
    end

    travel_to(first_day.order_deadline_at + 1.minute) do
      assert_no_difference "Order.count" do
        put_order order.id, { uid: user.hashid, cart: [] }
      end
    end
    assert_response :unprocessable_content
    assert_match(/has closed, so this order can't be cancelled/, JSON.parse(response.body)["message"])
  end

  test "admin can cancel any order by emptying the cart" do
    sign_in users(:maya)
    order = orders(:kyle_week2)
    before_deadline do
      put_order order.id, { cart: [] }
    end
    assert_response :success
    refute Order.exists?(order.id)
  end

  test "admin can update any order" do
    sign_in users(:maya)
    before_deadline do
      put_order orders(:kyle_week2).id, different_order_attrs
    end
    assert_response :success

    # Kyle's order now holds the admin's cart: 3 rye on each of two days plus a pay-it-forward.
    items = orders(:kyle_week2).reload.order_items
    assert_equal 6, items.select { |i| i.item_id == items(:rye).id }.sum(&:quantity)
    assert_equal 2, items.select { |i| i.item_id == items(:rye).id }.map(&:pickup_day_id).uniq.size
    assert_equal 1, items.count { |i| i.item_id == Item::PAY_IT_FORWARD_ID }
    assert_equal users(:kyle), orders(:kyle_week2).user, "the order stays Kyle's"
  end

  test "admin can order past deadline" do
    sign_in users(:maya)
    after_deadline do
      assert_order_placed
    end
  end

  test "an admin ordering for a member through their uid link is recorded as the admin" do
    sign_in users(:maya)
    before_deadline do
      assert_order_placed users(:ljf).hashid
    end
    order = Order.last
    assert_equal users(:ljf), order.user
    assert_equal users(:maya).id.to_s, order.versions.find_by(event: "create").whodunnit
  end

  test "a member ordering through their own uid link is recorded as the member" do
    before_deadline do
      assert_order_placed users(:ljf).hashid
    end
    assert_equal users(:ljf).id.to_s, Order.last.versions.find_by(event: "create").whodunnit
  end

  test "signed in user can create order" do
    sign_in users(:ljf)
    before_deadline do
      assert_order_placed
    end
  end

  test "unknown user cannot create order" do
    before_deadline do
      refute_order_placed
    end
    assert_response :unauthorized
  end

  # Guest checkout (email param) must not let an unauthenticated request place a
  # credit-spending order in an existing member's name — that would drain the
  # member's credits. A returning member with an existing account must sign in.
  test "guest email path cannot place an unpaid order for an existing member" do
    victim = users(:ljf)
    before_deadline do
      refute_ordered do
        post "/orders.json", params: order_attrs(nil).merge(email: victim.email), as: :json
      end
    end
    assert_response :unprocessable_content
  end

  test "guest email path cannot place a $0 order for an existing member" do
    victim = users(:ljf)
    before_deadline do
      refute_ordered do
        post "/orders.json", params: order_attrs(nil).merge(email: victim.email, price: 0), as: :json
      end
    end
    assert_response :unprocessable_content
  end

  test "new guest can still place a marketplace order by email" do
    before_deadline do
      assert_ordered do
        post "/orders.json", params: order_attrs(nil).merge(
          email: "newguest@example.com",
          first_name: "New", last_name: "Guest", phone: "555-0000", price: 0
        ), as: :json
      end
    end
    assert_response :success
    validate_json_schema :menu, response.body
    assert_equal "newguest@example.com", Order.last.user.email
  end

  test "non-admin user cannot order from a non-current non-holiday menu" do
    sign_in users(:jess)
    non_current_menu = menus(:week3)

    before_deadline do
      refute_ordered do
        post "/orders.json", params: {
          menu_id: non_current_menu.id,
          cart: [ { item_id: Menu.current.items.first.id, quantity: 1 } ]
        }, as: :json
      end
    end
    assert_order_error "this menu is not available for ordering"
  end

  test "creating holiday order returns regular menu as primary menu" do
    holiday_menu = menus(:passover_2026)
    travel_to(earliest_deadline(holiday_menu) - 1.day)
    holiday_menu.open_for_orders!

    sign_in users(:jess)

    item_id = holiday_menu.items.first.id
    pickup_day_id = holiday_menu.pickup_days.first.id

    travel_to(earliest_deadline(holiday_menu) - 2.hours) do
      assert_ordered do
        post "/orders.json", params: {
          menu_id: holiday_menu.id,
          cart: [ { item_id: item_id, quantity: 1, pickup_day_id: pickup_day_id } ]
        }, as: :json
      end
    end

    assert_response :success
    validate_json_schema :menu, response.body
    json = JSON.parse(response.body)

    # The primary menu should be the regular menu, not the holiday one
    assert_equal Menu.current.id, json["menu"]["id"], "primary menu should be the regular current menu"
    assert_equal holiday_menu.id, json["holidayMenu"]["id"], "holiday menu should be returned separately"
    assert_not_nil json["holidayOrder"], "holiday order should be present"
    assert_nil json["order"], "regular order slot should be empty for user with no regular order"
  end

  test "creating marketplace holiday order returns it in the holidayOrder slot" do
    holiday_menu = menus(:passover_2026)
    travel_to(earliest_deadline(holiday_menu) - 1.day)
    holiday_menu.open_for_orders!

    item_id = holiday_menu.items.first.id
    pickup_day_id = holiday_menu.pickup_days.first.id

    travel_to(earliest_deadline(holiday_menu) - 2.hours) do
      assert_ordered do
        assert_email_sent do
          post "/orders.json", params: {
            menu_id: holiday_menu.id,
            email: "marketplace@example.com",
            first_name: "Market",
            last_name: "Buyer",
            phone: "555-000-1234",
            price: 0,
            cart: [ { item_id: item_id, quantity: 1, pickup_day_id: pickup_day_id } ]
          }, as: :json
        end
      end
    end

    assert_response :success
    json = JSON.parse(response.body)

    assert_equal Menu.current.id, json["menu"]["id"], "primary menu should be the regular current menu"
    assert_equal holiday_menu.id, json["holidayMenu"]["id"], "holiday menu should be returned separately"
    assert_not_nil json["holidayOrder"], "holiday order should be in holidayOrder slot"
    assert_equal 0, json["holidayOrder"]["stripeChargeAmount"], "marketplace order should have stripe_charge_amount set"
    assert_nil json["order"], "regular order slot should be null for marketplace holiday order"
  end

  test "updating holiday order keeps it in the holidayOrder slot" do
    holiday_menu = menus(:passover_2026)
    travel_to(earliest_deadline(holiday_menu) - 1.day)
    holiday_menu.open_for_orders!

    sign_in users(:kyle)

    # kyle_passover fixture order exists
    holiday_order = orders(:kyle_passover)
    new_item_id = items(:matzo_toffee).id
    pickup_day_id = holiday_menu.pickup_days.first.id

    travel_to(earliest_deadline(holiday_menu) - 2.hours) do
      put "/orders/#{holiday_order.id}.json", params: {
        cart: [ { item_id: new_item_id, quantity: 2, pickup_day_id: pickup_day_id } ]
      }, as: :json
    end

    assert_response :success
    json = JSON.parse(response.body)

    assert_equal Menu.current.id, json["menu"]["id"], "primary menu is regular"
    assert_not_nil json["holidayOrder"], "holiday order should be in holidayOrder slot"
    assert_equal holiday_order.id, json["holidayOrder"]["id"]
  end

  # #341: the cart must only contain what the menu offers

  test "create rejects an item that isn't on the menu" do
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [ { item_id: items(:pumpkin).id, pickup_day_id: pickup_days(:w2_d1_thurs).id } ]

    assert_cart_rejected(/Pumpkin isn't on this menu/) do
      post "/orders.json", params: order, as: :json
    end
  end

  test "create rejects a pickup day from another menu" do
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [ { item_id: items(:rye).id, pickup_day_id: pickup_days(:w1_d1_thurs).id } ]

    assert_cart_rejected(/pickup day that isn't part of this menu/) do
      post "/orders.json", params: order, as: :json
    end
  end

  test "create rejects pay it forward with a pickup day from another menu" do
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [ { item_id: Item::PAY_IT_FORWARD_ID, pickup_day_id: pickup_days(:w1_d1_thurs).id } ]

    assert_cart_rejected(/pickup day that isn't part of this menu/) do
      post "/orders.json", params: order, as: :json
    end
  end

  test "create rejects an item on a pickup day it isn't offered" do
    menu_item_pickup_days(:w2_donut_sat).destroy!
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [ { item_id: items(:donuts).id, pickup_day_id: pickup_days(:w2_d2_sat).id } ]

    assert_cart_rejected(/Donuts isn't available for Saturday pickup/) do
      post "/orders.json", params: order, as: :json
    end
  end

  test "create rejects an unknown item id" do
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [ { item_id: 0, pickup_day_id: pickup_days(:w2_d1_thurs).id } ]

    assert_cart_rejected(/An item in your cart isn't on this menu/) do
      post "/orders.json", params: order, as: :json
    end
  end

  test "update rejects an item that isn't on the menu and leaves the order alone" do
    before_deadline { assert_order_placed users(:ljf).hashid }
    order = current_order_of(users(:ljf))
    order_items_before = order.order_items.pluck(:item_id, :pickup_day_id, :quantity)

    attrs = order_attrs(users(:ljf).hashid)
    attrs[:cart] = [ { item_id: items(:pumpkin).id, pickup_day_id: pickup_days(:w2_d1_thurs).id } ]
    assert_cart_rejected(/Pumpkin isn't on this menu/) { put_order order.id, attrs }

    assert_equal order_items_before, order.reload.order_items.pluck(:item_id, :pickup_day_id, :quantity)
  end

  test "update rejects a pickup day from another menu and leaves the order alone" do
    before_deadline { assert_order_placed users(:ljf).hashid }
    order = current_order_of(users(:ljf))
    order_items_before = order.order_items.pluck(:item_id, :pickup_day_id, :quantity)

    attrs = order_attrs(users(:ljf).hashid)
    attrs[:cart] = [ { item_id: items(:rye).id, pickup_day_id: pickup_days(:w1_d2_sat).id } ]
    assert_cart_rejected(/pickup day that isn't part of this menu/) { put_order order.id, attrs }

    assert_equal order_items_before, order.reload.order_items.pluck(:item_id, :pickup_day_id, :quantity)
  end

  test "update keeps lines already on the order after the menu drops them" do
    before_deadline { assert_order_placed users(:ljf).hashid }
    order = current_order_of(users(:ljf))
    order_item = order.order_items.sole
    MenuItemPickupDay.joins(:menu_item)
                     .where(menu_items: { menu_id: order.menu_id, item_id: order_item.item_id },
                            pickup_day_id: order_item.pickup_day_id)
                     .destroy_all

    # resubmitting the same line still works
    before_deadline do
      put_order order.id, order_attrs(users(:ljf).hashid).merge(cart: [
        { item_id: order_item.item_id, quantity: 2, pickup_day_id: order_item.pickup_day_id }
      ])
    end
    assert_success_and_validate
    assert_equal 2, order.reload.order_items.sole.quantity
  end

  # #410: menu_item_pickup_days.limit is enforced on the server.
  # kyle_week2 already has 1 rye for Thursday.

  test "create rejects a cart that would go over an item's limit" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 3)

    assert_cart_rejected("Only 2 Rye Five Ways left for Thursday. Please update your cart") do
      post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 3), as: :json
    end
  end

  test "create allows a cart that takes the last of an item" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 3)

    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 2), as: :json }
    end
    assert_success_and_validate
  end

  test "create sums cart lines for the same item and day against the limit" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 3)
    order = rye_thursday_order(users(:ljf).hashid, quantity: 1)
    order[:cart] << order[:cart].first.merge(quantity: 2)

    assert_cart_rejected(/Only 2 Rye Five Ways left for Thursday/) do
      post "/orders.json", params: order, as: :json
    end
  end

  test "create rejects an item with a limit of 0 as sold out" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 0)

    assert_cart_rejected("Rye Five Ways is sold out for Thursday. Please remove it from your cart") do
      post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 1), as: :json
    end
  end

  test "create treats a nil limit as unlimited" do
    assert_nil menu_item_pickup_days(:w2_rye_thurs).limit

    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 50), as: :json }
    end
    assert_success_and_validate
  end

  test "pay it forward is exempt from item limits" do
    MenuItemPickupDay.joins(:menu_item).where(menu_items: { menu_id: menus(:week2).id }).update_all(limit: 0)
    order = order_attrs(users(:ljf).hashid)
    order[:cart] = [ { item_id: Item::PAY_IT_FORWARD_ID, quantity: 5 } ]

    before_deadline do
      assert_ordered { post "/orders.json", params: order, as: :json }
    end
    assert_success_and_validate
  end

  test "update rejects raising a quantity over the limit and leaves the order alone" do
    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 1), as: :json }
    end
    order = current_order_of(users(:ljf))
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 3)

    assert_cart_rejected("Only 2 Rye Five Ways left for Thursday. Please update your cart") do
      put_order order.id, rye_thursday_order(users(:ljf).hashid, quantity: 3)
    end
    assert_equal 1, order.reload.order_items.sole.quantity
  end

  test "update doesn't count the order being edited against the limit" do
    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 1), as: :json }
    end
    order = current_order_of(users(:ljf))
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 4)

    before_deadline { put_order order.id, rye_thursday_order(users(:ljf).hashid, quantity: 3) }
    assert_success_and_validate
    assert_equal 3, order.reload.order_items.sole.quantity
  end

  test "update keeps or lowers a quantity even after the item sells out" do
    order = orders(:kyle_week2)
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 0)
    menu_item_pickup_days(:w2_donut_thurs).update!(limit: 0)
    thursday = pickup_days(:w2_d1_thurs).id

    before_deadline do
      put_order order.id, { uid: users(:kyle).hashid, cart: [
        { item_id: items(:rye).id, quantity: 1, pickup_day_id: thursday }
      ] }
    end
    assert_success_and_validate
    assert_equal [ [ items(:rye).id, 1 ] ], order.reload.order_items.pluck(:item_id, :quantity)

    before_deadline do
      put_order order.id, { uid: users(:kyle).hashid, cart: [
        { item_id: items(:rye).id, quantity: 2, pickup_day_id: thursday }
      ] }
    end
    assert_response :unprocessable_content
    assert_equal "Rye Five Ways is sold out for Thursday. Please remove it from your cart",
                 JSON.parse(response.body)["message"]
  end

  # A weekly limit (menu_items.limit_type "week") is one count shared by every
  # pickup day. kyle_week2 already has 1 rye for Thursday.

  def rye_week_order(hashid, thursday:, saturday:)
    { comment: "rye", uid: hashid, cart: [
      { item_id: items(:rye).id, quantity: thursday, pickup_day_id: pickup_days(:w2_d1_thurs).id },
      { item_id: items(:rye).id, quantity: saturday, pickup_day_id: pickup_days(:w2_d2_sat).id }
    ] }
  end

  test "a weekly limit counts the cart across every pickup day" do
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: 3)

    assert_cart_rejected("Only 2 Rye Five Ways left this week. Please update your cart") do
      post "/orders.json", params: rye_week_order(users(:ljf).hashid, thursday: 1, saturday: 2), as: :json
    end
  end

  test "a weekly limit lets a cart take the last of the week on any day" do
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: 3)

    before_deadline do
      assert_ordered { post "/orders.json", params: rye_week_order(users(:ljf).hashid, thursday: 1, saturday: 1), as: :json }
    end
    assert_success_and_validate
  end

  test "a weekly limit of 0 is sold out for the week" do
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: 0)

    assert_cart_rejected("Rye Five Ways is sold out this week. Please remove it from your cart") do
      post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 1), as: :json
    end
  end

  test "per-day limits don't apply while an item is limited per week" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 0)
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: 10)

    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 2), as: :json }
    end
    assert_success_and_validate
  end

  test "switching back to per day brings the per-day limits back" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 0)
    menu_items(:w2_rye).update!(limit_type: "day", weekly_limit: 10)

    assert_cart_rejected("Rye Five Ways is sold out for Thursday. Please remove it from your cart") do
      post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 1), as: :json
    end
  end

  test "a weekly item with no weekly limit is unlimited" do
    menu_item_pickup_days(:w2_rye_thurs).update!(limit: 0)
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: nil)

    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 5), as: :json }
    end
    assert_success_and_validate
  end

  test "editing an order doesn't count it against the weekly limit" do
    before_deadline do
      assert_ordered { post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: 1), as: :json }
    end
    order = current_order_of(users(:ljf))
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: 4) # 1 kyle + 1 ljf ordered

    before_deadline { put_order order.id, rye_week_order(users(:ljf).hashid, thursday: 1, saturday: 2) }
    assert_success_and_validate
    assert_equal 3, order.reload.order_items.sum(:quantity)
  end

  test "the menu shows what's left of a weekly limit on every day" do
    menu_items(:w2_rye).update!(limit_type: "week", weekly_limit: 5) # 1 already ordered

    get "/menu.json"
    rye = JSON.parse(response.body)["menu"]["items"].find { |i| i["id"] == items(:rye).id }
    assert_equal [ 4, 4 ], rye["pickupDays"].map { |d| d["remaining"] }
  end

  test "a member's $0 pay-what-you-can order uses no credits" do
    sign_in users(:ljf)
    balance = users(:ljf).credits

    before_deadline do
      assert_ordered do
        post "/orders.json", params: order_attrs(nil).merge(price: 0), as: :json
      end
    end

    assert_response :success
    assert_equal 0, Order.last.stripe_charge_amount
    assert_equal balance, users(:ljf).credits
  end

  # PUT /orders/:id swaps the cart and never charges, so an order that was paid
  # by card can't grow through an edit.

  test "update rejects adding to a card-paid order and leaves it alone" do
    order = card_paid_rye_order(users(:ljf), quantity: 2)

    before_deadline do
      assert_no_difference -> { order.order_items.sum(:quantity) } do
        refute_emails_sent do
          put_order order.id, rye_thursday_order(users(:ljf).hashid, quantity: 3)
        end
      end
    end

    assert_response :unprocessable_content
    assert_match(/already been paid for/, response.parsed_body["message"])
    assert_match(/#{Regexp.escape(Setting.shop.email_reply_to)}/, response.parsed_body["message"])
  end

  test "update rejects swapping a card-paid order for pricier items" do
    order = card_paid_rye_order(users(:ljf), quantity: 2) # $10

    before_deadline do
      put_order order.id, { uid: users(:ljf).hashid, cart: [
        { item_id: items(:donuts).id, quantity: 2, pickup_day_id: pickup_days(:w2_d1_thurs).id } # $12
      ] }
    end

    assert_response :unprocessable_content
    assert_equal [ items(:rye).id ], order.order_items.reload.map(&:item_id)
  end

  test "update rejects adding to a $0 pay-what-you-can order" do
    order = card_paid_rye_order(users(:ljf), quantity: 1, payment: StripeCheckout::Payment.free)

    before_deadline do
      put_order order.id, rye_thursday_order(users(:ljf).hashid, quantity: 4)
    end

    assert_response :unprocessable_content
    assert_equal 1, order.order_items.sum(:quantity)
  end

  test "update still lets a card-paid order keep or lower its total" do
    order = card_paid_rye_order(users(:ljf), quantity: 2) # $10

    before_deadline do
      # same total: a different loaf at the same price, on the other day
      put_order order.id, { uid: users(:ljf).hashid, cart: [
        { item_id: items(:classic).id, quantity: 2, pickup_day_id: pickup_days(:w2_d2_sat).id }
      ] }
      assert_response :success
      assert_equal [ items(:classic).id ], order.order_items.reload.map(&:item_id)

      put_order order.id, { uid: users(:ljf).hashid, cart: [
        { item_id: items(:classic).id, quantity: 1, pickup_day_id: pickup_days(:w2_d2_sat).id }
      ] }
      assert_response :success
      assert_equal 1, order.order_items.sum(:quantity)
    end
  end

  test "a later price rise doesn't lock a card-paid order's own items" do
    order = card_paid_rye_order(users(:ljf), quantity: 2)
    items(:rye).update!(price: 9)

    before_deadline do
      put_order order.id, { uid: users(:ljf).hashid, comments: "slice it please", cart: [
        { item_id: items(:rye).id, quantity: 2, pickup_day_id: pickup_days(:w2_d2_sat).id }
      ] }
    end

    assert_response :success
    assert_equal "slice it please", order.reload.comments
  end

  test "an admin can still add to a card-paid order" do
    order = card_paid_rye_order(users(:ljf), quantity: 2)
    sign_in users(:maya)

    before_deadline do
      put_order order.id, rye_thursday_order(nil, quantity: 3)
    end

    assert_response :success
    assert_equal 3, order.order_items.sum(:quantity)
  end

  # A negative quantity minted credits (the balance sums quantity * credits)
  # and slipped under every limit; a huge one overflowed the column (a 500).
  [ -2, 0, "abc", "1.5", "0x10", 2**31 ].each do |quantity|
    test "create rejects a quantity of #{quantity.inspect}" do
      user = users(:ljf)
      credits_before = user.credits
      assert_cart_rejected(/Quantities go from 1 to 99/) do
        post "/orders.json", params: rye_thursday_order(user.hashid, quantity: quantity), as: :json
      end
      assert_equal credits_before, user.credits
    end
  end

  test "a quantity sent as a string of digits still works" do
    before_deadline do
      post "/orders.json", params: rye_thursday_order(users(:ljf).hashid, quantity: "2"), as: :json
    end
    assert_success_and_validate
    assert_equal 2, current_order_of(users(:ljf)).order_items.sum(:quantity)
  end

  test "update rejects a negative quantity and leaves the order and credits alone" do
    user = users(:ljf)
    order = nil
    before_deadline do
      post "/orders.json", params: rye_thursday_order(user.hashid, quantity: 2), as: :json
      order = current_order_of(user)
    end
    credits_before = user.credits

    assert_cart_rejected(/Quantities go from 1 to 99/) do
      put_order order.id, rye_thursday_order(user.hashid, quantity: -5)
    end
    assert_equal 2, order.order_items.sum(:quantity)
    assert_equal credits_before, user.credits
  end

  test "update of a card-paid order rejects a negative quantity" do
    user = users(:ljf)
    order = card_paid_rye_order(user, quantity: 2)

    assert_cart_rejected(/Quantities go from 1 to 99/) do
      put_order order.id, { uid: user.hashid, cart: [
        { item_id: items(:rye).id, quantity: 4, pickup_day_id: pickup_days(:w2_d1_thurs).id },
        { item_id: items(:rye).id, quantity: -3, pickup_day_id: pickup_days(:w2_d2_sat).id }
      ] }
    end
    assert_equal 2, order.order_items.sum(:quantity)
  end

  test "the database refuses a quantity below 1" do
    order = orders(:kyle_week2)
    assert_raises(ActiveRecord::StatementInvalid) do
      OrderItem.insert_all!([ { order_id: order.id, item_id: items(:rye).id, pickup_day_id: pickup_days(:w2_d1_thurs).id,
                                quantity: -1, created_at: Time.current, updated_at: Time.current } ])
    end
  end

  # A cart that isn't a list of lines was a NoMethodError or TypeError (a 500)
  [ "x", [ 1 ], [ "x" ], { item_id: 1 } ].each do |cart|
    test "create rejects a cart shaped like #{cart.inspect}" do
      assert_cart_rejected(/couldn't read your cart/) do
        post "/orders.json", params: { uid: users(:ljf).hashid, cart: cart }, as: :json
      end
    end
  end

  test "update rejects a cart that isn't a list of lines" do
    before_deadline { assert_order_placed users(:ljf).hashid }
    order = current_order_of(users(:ljf))

    assert_cart_rejected(/couldn't read your cart/) do
      put_order order.id, { uid: users(:ljf).hashid, cart: "x" }
    end
    assert Order.exists?(order.id)
  end

  # Thursday has closed, Saturday is still open
  def between_deadlines(&block)
    travel_to(pickup_days(:w2_d1_thurs).order_deadline_at + 1.hour, &block)
  end

  def rye_order(hashid, thursday:, saturday:)
    cart = []
    cart << { item_id: items(:rye).id, quantity: thursday, pickup_day_id: pickup_days(:w2_d1_thurs).id } if thursday
    cart << { item_id: items(:rye).id, quantity: saturday, pickup_day_id: pickup_days(:w2_d2_sat).id } if saturday
    { comment: "rye", uid: hashid, cart: cart }
  end

  test "create rejects a line for a day whose ordering has closed" do
    between_deadlines do
      refute_ordered do
        post "/orders.json", params: rye_order(users(:ljf).hashid, thursday: 1, saturday: 1), as: :json
      end
    end
    assert_response :unprocessable_content
    assert_match(/Ordering for .* has closed. Please remove it from your cart/, JSON.parse(response.body)["message"])
  end

  test "create still takes a day that's open, and pay it forward, after another day closes" do
    between_deadlines do
      post "/orders.json", params: { uid: users(:ljf).hashid, cart: [
        { item_id: items(:rye).id, quantity: 1, pickup_day_id: pickup_days(:w2_d2_sat).id },
        { item_id: Item::PAY_IT_FORWARD_ID, quantity: 1 }
      ] }, as: :json
    end
    assert_success_and_validate
  end

  test "an admin may order for a day whose ordering has closed" do
    sign_in users(:maya)
    between_deadlines do
      post "/orders.json", params: rye_order(users(:ljf).hashid, thursday: 1, saturday: nil), as: :json
    end
    assert_success_and_validate
  end

  test "update keeps a closed day's lines as they were and changes an open day" do
    user = users(:ljf)
    before_deadline { post "/orders.json", params: rye_order(user.hashid, thursday: 2, saturday: 1), as: :json }
    order = current_order_of(user)

    between_deadlines { put_order order.id, rye_order(user.hashid, thursday: 2, saturday: 3) }

    assert_success_and_validate
    assert_equal({ pickup_days(:w2_d1_thurs).id => 2, pickup_days(:w2_d2_sat).id => 3 },
                 order.order_items.group(:pickup_day_id).sum(:quantity))
  end

  test "update rejects changing, adding to or dropping a closed day" do
    user = users(:ljf)
    before_deadline { post "/orders.json", params: rye_order(user.hashid, thursday: 2, saturday: 1), as: :json }
    order = current_order_of(user)

    [ rye_order(user.hashid, thursday: 3, saturday: 1),
      rye_order(user.hashid, thursday: 1, saturday: 1),
      rye_order(user.hashid, thursday: nil, saturday: 3) ].each do |attrs|
      between_deadlines { put_order order.id, attrs }
      assert_response :unprocessable_content
      assert_match(/has closed, so what's on it can't be changed/, JSON.parse(response.body)["message"])
    end
    assert_equal({ pickup_days(:w2_d1_thurs).id => 2, pickup_days(:w2_d2_sat).id => 1 },
                 order.order_items.group(:pickup_day_id).sum(:quantity))
  end

  test "update rejects adding a closed day to an order that didn't have it" do
    user = users(:ljf)
    before_deadline { post "/orders.json", params: rye_order(user.hashid, thursday: nil, saturday: 1), as: :json }
    order = current_order_of(user)

    between_deadlines { put_order order.id, rye_order(user.hashid, thursday: 1, saturday: 1) }
    assert_response :unprocessable_content
    assert_equal 1, order.order_items.count
  end

  private

  def card_paid_rye_order(user, quantity:, payment: nil)
    payment ||= StripeCheckout::Payment.new(payment_intent_id: "pi_test_paid", charge_id: "ch_test_paid",
                                            receipt_url: nil, amount: BigDecimal(5 * quantity))
    user.orders.create!(menu: menus(:week2), **payment.record_attrs).tap do |order|
      order.order_items.create!(item: items(:rye), pickup_day: pickup_days(:w2_d1_thurs), quantity: quantity)
    end
  end

  def rye_thursday_order(hashid, quantity:)
    { comment: "rye", uid: hashid, cart: [
      { item_id: items(:rye).id, quantity: quantity, pickup_day_id: pickup_days(:w2_d1_thurs).id }
    ] }
  end

  def assert_cart_rejected(message, &block)
    before_deadline do
      assert_no_difference -> { Order.count } do
        assert_no_difference -> { OrderItem.count }, &block
      end
    end
    assert_response :unprocessable_content
    assert_match message, JSON.parse(response.body)["message"]
  end

  def order_attrs(hashid)
    item_id = Menu.current.items.first.id
    pickup_day_id = Menu.current.pickup_days.first.id
    { comment: "test order", cart: [ { item_id: item_id, pickup_day_id: pickup_day_id } ] }.tap do |attrs|
      attrs[:uid] = hashid if hashid
    end
  end

  def different_order_attrs(hashid = nil)
    item_id = items(:rye).id
    pickup_day1_id = Menu.current.pickup_days.first.id
    pickup_day2_id = Menu.current.pickup_days.second.id
    { comment: "different", cart: [
      { item_id: item_id, quantity: 3, pickup_day_id: pickup_day1_id },
      { item_id: item_id, quantity: 3, pickup_day_id: pickup_day2_id },
      { item_id: Item::PAY_IT_FORWARD_ID, quantity: 1 }
    ] }.tap do |attrs|
      attrs[:uid] = hashid if hashid
    end
  end

  def assert_order_placed(hashid = nil)
    assert_email_sent do
      assert_ordered do
        post "/orders.json", params: order_attrs(hashid), as: :json
        assert_success_and_validate
      end
    end
  end

  def refute_order_placed(hashid = nil)
    refute_ordered do
      post "/orders.json", params: order_attrs(hashid), as: :json
    end
  end

  def put_order(order_id, params)
    put "/orders/#{order_id}.json", params: params, as: :json
  end

  def before_deadline(&block)
    travel_to(earliest_deadline(Menu.current) - 2.hours) do
      block.call
    end
  end

  def after_deadline(&block)
    travel_to(Menu.current.latest_deadline + 2.hours) do
      block.call
    end
  end

  def assert_success_and_validate
    assert_response :success
    validate_response_json_schema
  end

  def assert_order_error(message)
    assert_response :unprocessable_content
    validate_json_schema :order_error, response.body
    assert_equal message, JSON.parse(response.body)["message"]
  end

  def validate_response_json_schema
    json = JSON.load(response.body)
    validate_json_schema :menu, json
    refute_nil json["order"]
  end
end
