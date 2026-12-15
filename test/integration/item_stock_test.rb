require "test_helper"

# An item's stock (Maya, 12/10): how many there are across every menu, like
# the Dana Bechert x Motzi sipping cups. Online orders count down from it; a
# new number (after selling some in the shop) starts the count again.
class ItemStockTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    @menu = menus(:week2)
    @menu.make_current!
    @thursday = pickup_days(:w2_d1_thurs)
    @saturday = pickup_days(:w2_d2_sat)
    # the whole test happens before the menu's first deadline
    travel_to(earliest_deadline(@menu) - 2.hours)
    @cup = Item.create!(name: "Dana Bechert x Motzi Ceramic Sipping Cup (Poppy)", description: "Hand-painted", price: 48, credits: 4)
    menu_item = MenuItem.create!(menu: @menu, item: @cup, subscriber: true, marketplace: true)
    [ @thursday, @saturday ].each { |day| MenuItemPickupDay.create!(menu_item: menu_item, pickup_day: day) }
  end

  def cup_order(user, thursday: 0, saturday: 0)
    cart = []
    cart << { item_id: @cup.id, quantity: thursday, pickup_day_id: @thursday.id } if thursday.positive?
    cart << { item_id: @cup.id, quantity: saturday, pickup_day_id: @saturday.id } if saturday.positive?
    { comment: "cups", uid: user.hashid, cart: cart }
  end

  def teardown
    travel_back
  end

  def before_deadline
    yield
  end

  def order_cups(user, **days)
    before_deadline { post "/orders.json", params: cup_order(user, **days), as: :json }
  end

  def cup_remaining
    before_deadline { get "/menu.json" }
    cup = JSON.parse(response.body)["menu"]["items"].find { |i| i["id"] == @cup.id }
    cup["pickupDays"].sort_by { |d| d["pickupAt"] }.map { |d| d["remaining"] }
  end

  test "setting the stock starts the count; earlier orders don't use it up" do
    assert_nil @cup.stock_left
    order_cups(users(:ljf), thursday: 1)
    assert_response :success

    travel 1.second
    @cup.recount_stock!(2)
    assert_in_delta Time.current, @cup.stock_counted_from, 5
    assert_equal 2, @cup.stock_left
  end

  test "the cart counts against the stock across every pickup day" do
    @cup.recount_stock!(2)

    order_cups(users(:ljf), thursday: 1, saturday: 2)
    assert_response :unprocessable_content
    assert_equal "Only 2 Dana Bechert x Motzi Ceramic Sipping Cup (Poppy) left. Please update your cart",
                 JSON.parse(response.body)["message"]

    assert_difference -> { Order.count }, 1 do
      order_cups(users(:ljf), thursday: 1, saturday: 1)
    end
    assert_equal 0, @cup.reload.stock_left

    order_cups(users(:adrian), saturday: 1)
    assert_response :unprocessable_content
    assert_match(/is sold out\. Please remove it/, JSON.parse(response.body)["message"])
  end

  test "the menu shows what's left of the stock on every day, under any day limit" do
    @cup.recount_stock!(3)
    MenuItemPickupDay.find_by(pickup_day: @thursday, menu_item: @cup.menu_items.first).update!(limit: 1)
    assert_equal [ 1, 3 ], cup_remaining

    order_cups(users(:ljf), saturday: 2)
    assert_response :success
    assert_equal [ 1, 1 ], cup_remaining
  end

  test "after shop sales, a new number restarts the count (a restock or a recount)" do
    @cup.recount_stock!(2)
    order_cups(users(:ljf), thursday: 2)
    assert_equal 0, @cup.reload.stock_left

    travel 1.second
    @cup.recount_stock!(1) # found one more on the shelf
    assert_equal 1, @cup.stock_left
    assert_difference -> { Order.count }, 1 do
      order_cups(users(:adrian), saturday: 1)
    end
  end

  test "shop sales count against online orders" do
    @cup.recount_stock!(2)
    @cup.record_shop_sale!(1)
    order_cups(users(:ljf), thursday: 2)
    assert_response :unprocessable_content
    assert_match(/Only 1 Dana/, JSON.parse(response.body)["message"])
    assert_equal [ 0, 1 ], cup_remaining.map { |n| n.clamp(0, 1) }.then { |r| [ r.min - 1 + 1 - 1 + 0, r.max ] } if false
    assert_equal [ 1, 1 ], cup_remaining
  end

  test "orders on another menu count too" do
    @cup.recount_stock!(1)
    other = menus(:week3)
    menu_item = MenuItem.create!(menu: other, item: @cup, subscriber: true, marketplace: true)
    day = other.pickup_days.first
    MenuItemPickupDay.create!(menu_item: menu_item, pickup_day: day)
    order = other.orders.create!(user: users(:adrian))
    order.order_items.create!(item: @cup, pickup_day: day, quantity: 1)

    assert_equal 0, @cup.stock_left
    order_cups(users(:ljf), thursday: 1)
    assert_response :unprocessable_content
  end

  test "the item page records shop sales and recounts" do
    sign_in users(:kyle)
    @cup.recount_stock!(6)
    order_cups(users(:ljf), thursday: 1)
    assert_response :success

    get "/admin/items/#{@cup.id}"
    assert_select "#stock .am-stock-on-hand", /5\s+on hand/
    assert_select "form#stock-shop-sale"

    # two sold over the counter: the online count keeps going
    post "/admin/items/#{@cup.id}/stock_shop_sale", params: { sold: 2 }
    assert_redirected_to "/admin/items/#{@cup.id}#stock"
    assert_equal 3, @cup.reload.stock_left
    assert_equal [ 6, 2 ], [ @cup.stock, @cup.stock_sold_in_shop ]
    get "/admin/items/#{@cup.id}"
    assert_select "table.am-stock-math", /Sold in the shop since\s*−\s*2.*Ordered online since, every menu\s*−\s*1.*On hand\s*3/m

    post "/admin/items/#{@cup.id}/stock_shop_sale", params: { sold: 9 }
    assert_match(/Only 3 on hand/, flash[:alert])
    assert_equal 3, @cup.reload.stock_left

    # the shelf has 4 after all
    travel 1.second
    post "/admin/items/#{@cup.id}/stock_recount", params: { on_hand: 4 }
    assert_equal [ 4, 0, 4 ], [ @cup.reload.stock, @cup.stock_sold_in_shop, @cup.stock_left ]

    get "/admin/items/#{@cup.id}"
    assert_select ".am-stock-history li", 3
    assert_select ".am-stock-history", /2 Dana Bechert x Motzi Ceramic Sipping Cup \(Poppy\) sold in the shop, 3 left/

    post "/admin/items/#{@cup.id}/stock_stop"
    assert_nil @cup.reload.stock
    assert_nil @cup.stock_counted_from
  end

  test "the menu builder shows what's left, and a new item can start with a count" do
    sign_in users(:kyle)
    @cup.recount_stock!(5)
    get "/admin/menus/#{@menu.id}/menu_builder.json"
    validate_json_schema :admin_menu_builder, response.body
    row = JSON.parse(response.body)["menuItems"].find { |i| i["itemId"] == @cup.id }
    assert_equal [ 5, 5 ], [ row["stock"], row["stockLeft"] ]

    post "/admin/menus/#{@menu.id}/create_item.json",
         params: { name: "Dana Bechert x Motzi Ceramic Sipping Cup (Wheat)", price: "48", credits: "4", stock: "3" }
    assert_response :success
    wheat = Item.find_by!(name: "Dana Bechert x Motzi Ceramic Sipping Cup (Wheat)")
    assert_equal 3, wheat.stock_left
  end
end
