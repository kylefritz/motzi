require "test_helper"

class OrderTest < ActiveSupport::TestCase
  test "creation_lock_key differs across databases so parallel test workers don't share advisory locks" do
    user = users(:kyle)
    menu = menus(:week1)

    key_a = Order.creation_lock_key(user_id: user.id, menu_id: menu.id, database: "motzi_test-0")
    key_b = Order.creation_lock_key(user_id: user.id, menu_id: menu.id, database: "motzi_test-1")

    refute_equal key_a, key_b
  end

  test "creation_lock_key is stable for the same inputs" do
    user = users(:kyle)
    menu = menus(:week1)

    assert_equal Order.creation_lock_key(user_id: user.id, menu_id: menu.id, database: "motzi"),
      Order.creation_lock_key(user_id: user.id, menu_id: menu.id, database: "motzi")
    refute_equal Order.creation_lock_key(user_id: user.id, menu_id: menu.id, database: "motzi"),
      Order.creation_lock_key(user_id: user.id, menu_id: menus(:week2).id, database: "motzi")
  end

  test "creation_lock_key defaults to the current database and fits a bigint advisory lock" do
    user = users(:kyle)
    menu = menus(:week1)
    database = Order.connection.current_database

    key = Order.creation_lock_key(user_id: user.id, menu_id: menu.id)

    assert_equal Order.creation_lock_key(user_id: user.id, menu_id: menu.id, database: database), key
    assert_nothing_raised do
      Order.transaction do
        Order.connection.execute(Order.sanitize_sql_array([ "SELECT pg_advisory_xact_lock(?)", key ]))
      end
    end
  end
  test "items associate to orders" do
    w1 = orders(:kyle_week1)
    assert_equal 1, w1.order_items.count

    w2 = orders(:kyle_week2)
    assert_equal 2, w2.order_items.count

    item_names = w2.order_items.map(&:item).map(&:name)
    assert_includes item_names, items(:donuts).name, "got donuts"
  end

  test "associate orders to users" do
    kyle = users(:kyle)
    assert_equal 4, kyle.orders.count
  end

  test "with_comments" do
    assert_difference "Order.with_comments.size", 1 do
      Order.create!(comments: "asd", menu: menus(:week2), user: users(:ljf))
    end

    assert_difference "Order.with_comments.size", 0, "white space" do
      Order.create!(comments: "   ", menu: menus(:week2), user: users(:ljf))
    end

    assert_difference "Order.with_comments.size", 0, "empty string" do
      Order.create!(comments: "", menu: menus(:week2), user: users(:ljf))
    end
  end

  test "retail_price and credits use order-time snapshots, not current item pricing" do
    order = orders(:kyle_week2)
    assert_equal 11, order.retail_price
    assert_equal 2, order.credits

    items(:donuts).update!(price: 99, credits: 42)

    assert_equal 11, order.reload.retail_price
    assert_equal 2, order.reload.credits
  end

  test "item_list" do
    assert_equal "Thu: Donuts; Rye Five Ways", orders(:kyle_week2).item_list
    assert_equal 11, orders(:kyle_week2).retail_price

    thu, sat = menus(:week1).pickup_days

    orders(:ljf_week1).tap do |o|
      o.order_items.create!(item: items(:classic), quantity: 1, pickup_day: thu)
      o.order_items.create!(item: items(:pumpkin), quantity: 5, pickup_day: thu)
      o.order_items.create!(item: items(:pumpkin), quantity: 1, pickup_day: thu)

      assert_equal "Thu: Classic; 6x Pumpkin. Sat: Classic", o.item_list
      assert_equal "Thursday 1/3: Classic; 6x Pumpkin. Saturday 1/5: Classic", o.item_list(long_days: true)
      assert_equal [ thu, sat ], o.pickup_days_with_items

      assert_equal 40, o.retail_price
    end

    Order.create!(menu: menus(:week1), user: users(:kyle)).tap do |o|
      o.order_items.create!(item: items(:pumpkin), quantity: 1, pickup_day: thu)
      o.order_items.create!(item: items(:pay_it_forward), quantity: 1, pickup_day: thu)
      assert_equal "Thu: Pumpkin. Pay it forward", o.item_list
      assert_equal "Thursday 1/3: Pumpkin. Pay it forward", o.item_list(long_days: true)

      o.order_items.create!(item: items(:pay_it_forward), quantity: 2, pickup_day: thu)
      assert_equal "Thu: Pumpkin. 3x Pay it forward", o.item_list
    end

    Order.create!(menu: menus(:week1), user: users(:kyle)).tap do |o|
      assert_equal "No items", o.item_list
    end
  end

  test "item_list runs no queries when lines and their days are preloaded" do
    thu, sat = menus(:week1).pickup_days
    order = orders(:ljf_week1)
    order.order_items.create!(item: items(:classic), quantity: 1, pickup_day: thu)
    expected = order.reload.item_list
    expected_days = order.pickup_days_with_items
    assert_equal [ thu, sat ], expected_days

    # /admin/orders.csv and the member page's credit ledger call item_list on
    # every order; it used to look the days up again (one query per order).
    preloaded = Order.includes(order_items: [ :item, :pickup_day ]).find(order.id)
    sqls = []
    counter = ->(*, payload) { sqls << payload[:sql] unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
      assert_equal expected, preloaded.item_list
      assert_equal expected_days, preloaded.pickup_days_with_items
    end
    assert_empty sqls
  end

  test "marketplace" do
    assert_equal 0, Order.marketplace.count
    Order.update_all(stripe_charge_amount: 6.0)
    assert_equal Order.count, Order.marketplace.count
  end

  test "items_for_pickup" do
    o = orders(:kyle_week1)
    day1, day2 = o.menu.pickup_days
    assert_equal 1, o.items_for_pickup(day1).count
    assert_equal 0, o.items_for_pickup(day2).count

    o.order_items.create!(item: items(:classic), quantity: 1, pickup_day: day2)
    o.order_items.create!(item: items(:classic), quantity: 1, pickup_day: day2)
    assert_equal 2, o.items_for_pickup(day2).count

    o.order_items.create!(item_id: Item::PAY_IT_FORWARD_ID, quantity: 1, pickup_day: day2)
    assert_equal 2, o.items_for_pickup(day2).count
  end

  test "comments_html renders markdown formatting" do
    o = orders(:kyle_week1)
    o.update!(comments: "**bold** and a [link](https://example.com)")
    html = o.comments_html
    assert_includes html, "<strong>bold</strong>"
    assert_includes html, 'href="https://example.com"'
  end

  test "comments_html is nil when comments are blank" do
    assert_nil orders(:adrian_week1).comments_html
  end

  # Order comments are member-supplied free text rendered into the admin panel
  # (app/admin/orders.rb, app/admin/dashboard.rb). They must never carry active
  # HTML into an admin session.
  test "comments_html strips script tags" do
    o = orders(:kyle_week1)
    o.update!(comments: "hi <script>alert(document.cookie)</script>")
    refute_includes o.comments_html, "<script>"
  end

  test "comments_html strips inline event handlers" do
    o = orders(:kyle_week1)
    o.update!(comments: "<img src=x onerror=alert(1)>")
    refute_includes o.comments_html, "onerror"
  end

  test "comments_html strips javascript: links" do
    o = orders(:kyle_week1)
    o.update!(comments: "[click me](javascript:alert(document.cookie))")
    refute_includes o.comments_html, "javascript:"
  end
end
