require "test_helper"

class Admin::MenuControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/menus"
    assert_response :success
  end

  # The index is a compact list: each row used to carry every item, a sales
  # table and the pickup days (1,560px wide, ~104,000px tall).
  test "index is one line per menu, with counts and no per-row sales" do
    get "/admin/menus"
    assert_response :success
    assert_select "table.sales", count: 0
    assert_select "#index_table_menus ul", count: 0
    menu = menus(:week2)
    assert_select "tr#menu_#{menu.id}" do
      assert_select "td.col-name .status_tag", text: /Current/i
      assert_select "td.col-pickup_days", text: "Thu, Sat"
      assert_select "td.col-items", text: "3"
      assert_select "td.col-orders a[href*='menu_id_eq']", text: menu.orders.count.to_s
    end
  end

  test "index doesn't run more queries as menus are added" do
    add_menu = lambda do |week_id|
      menu = Menu.create!(name: "extra #{week_id}", week_id: week_id)
      menu.pickup_days.create!(pickup_at: 1.week.from_now, order_deadline_at: 6.days.from_now)
      menu.menu_items.create!(item: items(:classic))
    end
    add_menu.call("98w01") # a write, so the baseline isn't answered from the query cache
    before = count_queries { get "/admin/menus" }
    %w[98w02 98w03 98w04].each(&add_menu)
    after = count_queries { get "/admin/menus" }
    assert_operator after, :<=, before + 1, "three more menus must not cost a query (or more) each"
  end

  test "get show" do
    obj = menus(:week2)
    get "/admin/menus/#{obj.id}"
    assert_response :success
  end

  # The builder used to sit in a cell of the attributes table, under Sales and
  # three long notes.
  test "show puts the builder in its own panel, above the notes and sales" do
    menu = menus(:week2)
    menu.update!(subscriber_note: "Hello *subscribers*, this week we have rye. " * 5, menu_note: "", day_of_note: nil)
    get "/admin/menus/#{menu.id}"
    assert_response :success

    assert_select ".attributes_table #react-builder", count: 0
    assert_select "#menu-builder.panel #react-builder"
    assert_select ".attributes_table .row-week_id .status_tag", text: /Current/i
    assert_select ".attributes_table form[action$='/test_email'] button", text: "Send yourself a test menu email"

    # notes: closed <details>, with the start of the note in the summary
    assert_select "#menu-notes details:not([open])", count: 1
    assert_select "#menu-notes details summary", text: /\ASubscriber note: Hello subscribers, this week.*\.\.\.\z/
    assert_select "#menu-notes details em", text: "subscribers"
    assert_select "#menu-notes p", text: /Menu note: none/
    assert_select "#menu-notes a[href='/admin/menus/#{menu.id}/edit']", text: "Edit notes"

    # sales once (the "Pay what you can" panel repeated the same table)
    assert_select "table.sales", count: 1
    order = css_select("#menu-builder, #menu-notes, table.sales").map { |node| node["id"] || node["class"] }
    assert_equal %w[menu-builder menu-notes sales], order
  end

  test "get show after menu has been emailed" do
    menu = menus(:week2)
    menu.update!(emailed_at: 1.hour.ago)
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select "strong[title]", text: /hour/
  end

  test "get edit" do
    obj = menus(:week2)
    get "/admin/menus/#{obj.id}/edit"
    assert_response :success
  end

  test "create menu with a week_id already taken re-renders the form instead of erroring" do
    taken = menus(:week1)
    assert_no_difference "Menu.unscoped.count" do
      post "/admin/menus", params: { menu: { name: "Dup", week_id: taken.week_id, menu_type: taken.menu_type } }
    end
    assert_response :success
    assert_match "has already been taken", response.body
  end

  test "new menu form disables weeks taken by the same menu type and preselects the first free week" do
    # a week no fixture uses: in 26w50 the pizza_night fixture also took it
    travel_to Time.zone.parse("2027-06-02 10:00")
    this_week = Time.zone.now.week_id
    next_week = (Time.zone.now + 1.week).week_id
    Menu.create!(name: "taken", week_id: this_week, menu_type: "regular")
    get "/admin/menus/new"
    assert_response :success
    assert_select "select#menu_week_id option[value=?][disabled]", this_week
    assert_select "select#menu_week_id option[value=?][data-taken=?]", this_week, "regular"
    assert_select "select#menu_week_id option[value=?][selected]", next_week
    assert_select "select#menu_week_id option[value='']", count: 0
  end

  test "new menu form renders the week picker select with readable labels" do
    travel_to Time.zone.parse("2026-12-23 10:00") # 26w52, so the list crosses New Year
    Menu.create!(name: "taken", week_id: "26w53", menu_type: "regular")
    get "/admin/menus/new"
    assert_response :success
    assert_select "select#menu_week_id[name='menu[week_id]'][data-week-picker][data-type-source='menu_menu_type']" \
                  "[data-this-week='2026-12-20']"
    assert_select "select#menu_week_id option", 11
    assert_select "select#menu_week_id option[value='26w52'][data-sunday='2026-12-20']",
                  "Sun Dec 20 – Sat Dec 26 · 26w52 (this week)"
    assert_select "select#menu_week_id option[value='26w53'][data-sunday='2026-12-27'][data-taken='regular'][disabled]",
                  /Sun Dec 27 – Sat Jan 2 · 26w53 \(has (empty draft #\d+|regular)\)/
    assert_select "select#menu_week_id option[value='27w01'][data-sunday='2027-01-03']"
    assert_select "script[src*='week_picker']"
  end

  test "create saves the week picked in the picker" do
    travel_to Time.zone.parse("2027-06-02 10:00")
    week_id = (Time.zone.now + 2.weeks).week_id
    assert_difference "Menu.unscoped.count", 1 do
      post "/admin/menus", params: { menu: { name: "Picked", week_id: week_id, menu_type: "regular" } }
    end
    assert_equal week_id, Menu.unscoped.find_by!(name: "Picked").week_id
  end

  test "edit form locks the week for a menu that has been emailed" do
    menu = menus(:week3)
    menu.update!(emailed_at: 1.hour.ago)
    get "/admin/menus/#{menu.id}/edit"
    assert_response :success
    assert_select "select#menu_week_id", count: 0
    assert_match "create a new menu", response.body
  end

  # Regression for error_events #2048, #2214: moving an editable menu onto a
  # week that already has one raised PG::UniqueViolation (a 500).
  test "update onto a week already taken re-renders the form instead of erroring" do
    menu = Menu.create!(name: "Unsent Menu", week_id: "99w02", menu_type: "regular")
    patch "/admin/menus/#{menu.id}", params: { menu: { week_id: menus(:week1).week_id } }
    assert_response :success
    assert_match "has already been taken", response.body
    assert_equal "99w02", menu.reload.week_id
  end

  test "update refuses to move a menu with orders to another week" do
    menu = menus(:week1)
    patch "/admin/menus/#{menu.id}", params: { menu: { week_id: "19w09" } }
    assert_response :success
    assert_match "changed after the menu has been emailed or has orders", response.body
    assert_equal "19w01", menu.reload.week_id
  end

  test "delete menu with no orders" do
    menu = Menu.create!(name: "Empty Menu", week_id: "99w01", menu_type: "regular")
    assert_difference "Menu.unscoped.count", -1 do
      post "/admin/menus/#{menu.id}/delete_menu"
    end
    assert_redirected_to "/admin/menus"
    follow_redirect!
    assert_match "has been deleted", response.body
  end

  test "delete menu blocked when it has orders" do
    menu = menus(:week1) # has orders in fixtures
    assert_no_difference "Menu.unscoped.count" do
      post "/admin/menus/#{menu.id}/delete_menu"
    end
    assert_redirected_to "/admin/menus/#{menu.id}"
  end

  test "delete button shown on menu with no orders" do
    menu = Menu.create!(name: "Empty Menu", week_id: "99w01", menu_type: "regular")
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".danger-zone a.action-danger", text: /Delete Menu/
  end

  test "delete menu cascades to pickup_days and menu_items" do
    menu = Menu.create!(name: "Cascade Test", week_id: "99w02", menu_type: "regular")
    menu.pickup_days.create!(pickup_at: 1.week.from_now, order_deadline_at: 6.days.from_now)
    menu.menu_items.create!(item: items(:classic), subscriber: true)

    assert_difference [ "Menu.unscoped.count", "PickupDay.count", "MenuItem.count" ], -1 do
      post "/admin/menus/#{menu.id}/delete_menu"
    end
    assert_redirected_to "/admin/menus"
  end

  test "danger zone shows message instead of delete button for current menu" do
    menu = menus(:week2) # current menu (set in setup)
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".danger-zone a.action-danger", count: 0
    assert_select ".danger-zone a.action-disabled", count: 0
    assert_select ".danger-zone", text: /current menu/
  end

  test "delete button disabled on menu with orders" do
    menu = menus(:week1)
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".danger-zone a.action-danger", count: 0
    assert_select '.danger-zone a.action-disabled[href*="orders"]', text: /Show.*orders/
  end

  test "workflow: delete orders then delete menu" do
    menu = menus(:week1)
    orders = menu.orders.to_a
    assert orders.size > 0, "menu should have orders"

    # Step 1: Menu show page shows "Show N orders" (can't delete yet)
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".danger-zone a.action-disabled", text: /Show #{orders.size} orders/
    assert_select ".danger-zone a.action-danger", count: 0

    # Step 2: Delete each order
    orders.each do |order|
      delete "/admin/orders/#{order.id}"
      assert_redirected_to "/admin/orders"
    end
    assert_equal 0, menu.orders.reload.count

    # Step 3: Menu show page now shows "Delete Menu" button
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".danger-zone a.action-danger", text: /Delete Menu/
    assert_select ".danger-zone a.action-disabled", count: 0

    # Step 4: Delete the menu
    assert_difference "Menu.unscoped.count", -1 do
      post "/admin/menus/#{menu.id}/delete_menu"
    end
    assert_redirected_to "/admin/menus"
    follow_redirect!
    assert_match "has been deleted", response.body
  end

  test "delete menu blocked when it is the current regular menu" do
    menu = menus(:week2) # made current in setup
    assert menu.current?, "week2 should be the current menu"
    assert_no_difference "Menu.unscoped.count" do
      post "/admin/menus/#{menu.id}/delete_menu"
    end
    assert_redirected_to "/admin/menus/#{menu.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /delete the current menu/
  end

  test "delete menu blocked when it is the current holiday menu" do
    menu = menus(:passover_2026)
    menu.make_current!
    assert menu.current?, "passover_2026 should be the current menu"
    assert_no_difference "Menu.unscoped.count" do
      post "/admin/menus/#{menu.id}/delete_menu"
    end
    assert_redirected_to "/admin/menus/#{menu.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /delete the current menu/
  end

  test "regular menu show page includes Credit Sales row" do
    menu = menus(:week1)
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".sales tbody tr", text: /Credit Sales/
  end

  test "holiday menu show page does not include Credit Sales row" do
    menu = menus(:passover_2026)
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".sales tbody tr", text: /Credit Sales/, count: 0
  end

  test "get menu_items" do
    obj = menus(:week2)
    get "/admin/menus/#{obj.id}/menu_builder.json"
    assert_response :success

    validate_json_schema :admin_menu_builder, @response.body
  end

  test "builder adds an item as fixed price and toggles it back" do
    menu = menus(:week3)
    post "/admin/menus/#{menu.id}/menu_item.json", params: {
      item_id: items(:donuts).id, subscriber: true, marketplace: true,
      pay_what_you_can: false, pickup_day_ids: menu.pickup_days.pluck(:id)
    }, as: :json
    assert_response :success
    validate_json_schema :admin_menu_builder, @response.body
    menu_item = menu.menu_items.find_by!(item: items(:donuts))
    refute menu_item.pay_what_you_can
    added = JSON.parse(@response.body)["menuItems"].find { |mi| mi["menuItemId"] == menu_item.id }
    assert_equal false, added["payWhatYouCan"]

    patch "/admin/menu_items/#{menu_item.id}.json", params: { payWhatYouCan: true }, as: :json
    assert menu_item.reload.pay_what_you_can
  end

  test "builder adds items as pay what you can by default" do
    menu = menus(:week3)
    post "/admin/menus/#{menu.id}/menu_item.json", params: {
      item_id: items(:donuts).id, subscriber: true, marketplace: true,
      pickup_day_ids: menu.pickup_days.pluck(:id)
    }, as: :json
    assert_response :success
    assert menu.menu_items.find_by!(item: items(:donuts)).pay_what_you_can
  end

  test "builder adds an item at the end, on the days given, with limits" do
    menu = menus(:week2)
    thursday, saturday = pickup_days(:w2_d1_thurs), pickup_days(:w2_d2_sat)
    post "/admin/menus/#{menu.id}/menu_item.json", params: {
      itemId: items(:pumpkin).id, subscriber: true, marketplace: false, payWhatYouCan: true,
      pickupDayIds: [ thursday.id, saturday.id ], limits: { thursday.id.to_s => 12, saturday.id.to_s => 0 }
    }, as: :json
    assert_response :success
    validate_json_schema :admin_menu_builder, @response.body

    json = JSON.parse(@response.body)
    added = json["menuItems"].last
    assert_equal "Pumpkin", added["name"], "appended to the end of the menu"
    assert_equal added["menuItemId"], json["addedMenuItemId"]
    assert_equal [ true, false ], added.values_at("subscriber", "marketplace")
    assert_equal({ thursday.id => 12, saturday.id => 0 }, added["pickupDays"].to_h { |d| [ d["pickupDayId"], d["limit"] ] })
    assert_equal [ 1, 2, 3, 4 ], json["menuItems"].map { |mi| mi["sortOrder"] }, "the unsorted menu was numbered"
  end

  test "builder adds an item with a weekly limit (undo of a removed weekly item)" do
    menu = menus(:week3)
    post "/admin/menus/#{menu.id}/menu_item.json", params: {
      itemId: items(:donuts).id, pickupDayIds: menu.pickup_days.pluck(:id), limitType: "week", weeklyLimit: 20, sortOrder: 7
    }, as: :json
    assert_response :success
    assert_equal [ "week", 20, 7 ], menu.menu_items.find_by!(item: items(:donuts)).values_at(:limit_type, :weekly_limit, :sort_order)
  end

  test "builder refuses to add an item that's already on the menu" do
    menu = menus(:week2)
    assert_no_difference "MenuItem.count" do
      post "/admin/menus/#{menu.id}/menu_item.json", params: {
        itemId: items(:rye).id, subscriber: true, marketplace: true, pickupDayIds: menu.pickup_days.pluck(:id)
      }, as: :json
    end
    assert_response :unprocessable_content
    assert_equal({ "error" => "Rye Five Ways is already on this menu." }, JSON.parse(@response.body))
  end

  test "builder add with an item that's gone is a 422 with words" do
    post "/admin/menus/#{menus(:week2).id}/menu_item.json", params: { itemId: 0, pickupDayIds: [] }, as: :json
    assert_response :unprocessable_content
    assert_match "isn't in the item list", JSON.parse(@response.body)["error"]
  end

  test "builder JSON counts what members have ordered of each item" do
    menu = menus(:week1)
    get "/admin/menus/#{menu.id}/menu_builder.json"
    assert_response :success
    counts = JSON.parse(@response.body)["menuItems"].to_h { |mi| [ mi["itemId"], mi["orderedCount"] ] }
    expected = menu.order_items.group(:item_id).sum(:quantity)
    assert expected.values.sum.positive?, "the fixture menu has orders"
    assert_equal menu.menu_items.to_h { |mi| [ mi.item_id, expected.fetch(mi.item_id, 0) ] }, counts
  end

  test "builder JSON gives the week's Thursday as the first pickup date, and no list of menus" do
    menu = menus(:week2)
    get "/admin/menus/#{menu.id}/menu_builder.json"
    json = JSON.parse(@response.body)
    assert_equal menu.week_id, json["weekId"]
    assert_equal (Time.zone.from_week_id(menu.week_id) + 4.days).to_date.iso8601, json["defaultPickupDate"]
    assert Date.parse(json["defaultPickupDate"]).thursday?
    assert_nil json["addedMenuItemId"]
    assert_equal [], json["recentMenus"], "moved to copy_sources.json"
  end

  test "builder JSON doesn't run a query per menu item" do
    menu = menus(:week2)
    # a write first, so the baseline isn't answered from the query cache
    MenuItemAdder.call(menu: menu, item: items(:plain_red), pickup_day_ids: menu.pickup_days.pluck(:id))
    before = count_queries { get "/admin/menus/#{menu.id}/menu_builder.json" }
    [ items(:pumpkin), items(:almond_cake), items(:matzo_toffee) ].each do |item|
      MenuItemAdder.call(menu: menu, item: item, pickup_day_ids: menu.pickup_days.pluck(:id))
    end
    after = count_queries { get "/admin/menus/#{menu.id}/menu_builder.json" }
    assert_operator after, :<=, before
  end

  test "copy_sources lists the other menus, newest first, and suggests last week's" do
    menu = menus(:week3)
    get "/admin/menus/#{menu.id}/copy_sources.json"
    assert_response :success
    validate_json_schema :admin_copy_sources, @response.body
    json = JSON.parse(@response.body)
    refute_includes json["menus"].map { |m| m["id"] }, menu.id
    assert_equal json["menus"].map { |m| m["weekId"].downcase }.sort.reverse, json["menus"].map { |m| m["weekId"].downcase }
    week2 = json["menus"].find { |m| m["id"] == menus(:week2).id }
    assert_equal({ "name" => menus(:week2).name, "pickupDaysLabel" => "Thu, Sat", "itemCount" => 3 },
                 week2.slice("name", "pickupDaysLabel", "itemCount"))
    assert_equal menus(:week2).id, json["suggestedId"], "the newest regular menu before this week that has items"
  end

  test "create_item makes a new item with a photo and puts it on the menu" do
    menu = menus(:week2)
    days = menu.pickup_days.pluck(:id)
    assert_difference [ "Item.count", "MenuItem.count" ], 1 do
      assert_difference "MenuItemPickupDay.count", 2 do
        post "/admin/menus/#{menu.id}/create_item.json", params: {
          name: " Olive  Loaf ", description: "Castelvetrano olives", price: "7.50", credits: "2",
          image: fixture_file_upload("bread-corn.jpg", "image/jpeg"),
          subscriber: "true", marketplace: "false", pay_what_you_can: "false", pickup_day_ids: days
        }
      end
    end
    assert_response :success
    validate_json_schema :admin_menu_builder, @response.body

    item = Item.find_by!(name: "Olive Loaf")
    assert_equal [ "Castelvetrano olives", 7.5, 2 ], [ item.description, item.price.to_f, item.credits ]
    assert item.image.attached?
    assert_equal "olive-loaf.jpg", item.image.filename.to_s, "named after the item"

    json = JSON.parse(@response.body)
    added = json["menuItems"].find { |mi| mi["menuItemId"] == json["addedMenuItemId"] }
    assert_equal [ "Olive Loaf", 7.5, 2, true, false, false ],
                 added.values_at("name", "price", "credits", "subscriber", "marketplace", "payWhatYouCan")
    assert_match %r{/olive-loaf\.jpg\z}, added["image"]
    assert_equal days.sort, added["pickupDays"].map { |d| d["pickupDayId"] }.sort
    assert_equal json["menuItems"].last, added

    # and it's in the picker's list for the next menu
    get "/admin/items.json"
    assert_includes JSON.parse(@response.body)["items"].map { |i| i["name"] }, "Olive Loaf"
  end

  test "create_item says what's missing and saves nothing" do
    menu = menus(:week2)
    assert_no_difference [ "Item.count", "MenuItem.count" ] do
      post "/admin/menus/#{menu.id}/create_item.json", params: { name: "", price: "0", credits: "0", pickup_day_ids: [] }
    end
    assert_response :unprocessable_content
    json = JSON.parse(@response.body)
    assert_equal({ "name" => "Name is needed.", "price" => "Price must be more than $0.",
                   "credits" => "Credits must be 1 or more." }, json["errors"])
    assert_equal "Name is needed.", json["error"]
  end

  test "create_item points at the item that already has the name" do
    menu = menus(:week3)
    assert_no_difference "Item.count" do
      post "/admin/menus/#{menu.id}/create_item.json", params: { name: "classic", price: "5", credits: "1" }
      assert_equal "There's already an item called Classic. Add that one instead.", JSON.parse(@response.body)["errors"]["name"]
      post "/admin/menus/#{menus(:week2).id}/create_item.json", params: { name: "CLASSIC", price: "5", credits: "1" }
      assert_equal "Classic is already on this menu.", JSON.parse(@response.body)["errors"]["name"]
    end
    assert_response :unprocessable_content
  end

  test "create_item refuses a photo that isn't a picture" do
    menu = menus(:week2)
    assert_no_difference [ "Item.count", "MenuItem.count", "ActiveStorage::Blob.count" ] do
      post "/admin/menus/#{menu.id}/create_item.json", params: {
        name: "Letterpress Loaf", price: "6", credits: "1",
        image: fixture_file_upload("letterpress.pdf", "image/jpeg")
      }
    end
    assert_response :unprocessable_content
    assert_equal({ "photo" => "Photo needs to be a picture (JPEG, PNG, HEIC or WebP)." }, JSON.parse(@response.body)["errors"])
  end

  test "builder removes one pickup day from a menu item" do
    menu = menus(:week2)
    menu_item = menu_items(:w2_rye)
    thursday = pickup_days(:w2_d1_thurs)

    assert_difference "MenuItemPickupDay.count", -1 do
      post "/admin/menus/#{menu.id}/remove_menu_item_pickup_day.json",
           params: { menu_item_id: menu_item.id, pickup_day_id: thursday.id }, as: :json
    end

    assert_response :success
    validate_json_schema :admin_menu_builder, @response.body
    assert_equal [ pickup_days(:w2_d2_sat).id ], menu_item.reload.menu_item_pickup_days.pluck(:pickup_day_id)
    rye = JSON.parse(@response.body)["menuItems"].find { |mi| mi["menuItemId"] == menu_item.id }
    assert_equal 1, rye["pickupDays"].size
  end

  # A double click sent the second request for a day already removed:
  # find_by returned nil and destroy! raised NoMethodError (a 500).
  test "removing a pickup day twice is a 404, not a 500" do
    menu = menus(:week2)
    menu_item = menu.menu_items.joins(:menu_item_pickup_days).first
    day_id = menu_item.menu_item_pickup_days.first.pickup_day_id
    params = { menu_item_id: menu_item.id, pickup_day_id: day_id }

    post "/admin/menus/#{menu.id}/remove_menu_item_pickup_day.json", params: params, as: :json
    assert_response :success
    post "/admin/menus/#{menu.id}/remove_menu_item_pickup_day.json", params: params, as: :json
    assert_response :not_found
  end

  test "removing a pickup day only reaches this menu's items" do
    other = menus(:week1).menu_items.joins(:menu_item_pickup_days).first
    mipd = other.menu_item_pickup_days.first

    assert_no_difference "MenuItemPickupDay.count" do
      post "/admin/menus/#{menus(:week2).id}/remove_menu_item_pickup_day.json",
           params: { menu_item_id: other.id, pickup_day_id: mipd.pickup_day_id }, as: :json
    end
    assert_response :not_found
  end

  test "builder removes one item from the menu and leaves the rest" do
    menu = menus(:week2)

    assert_difference -> { menu.menu_items.count } => -1, "MenuItemPickupDay.count" => -2 do
      post "/admin/menus/#{menu.id}/remove_menu_item.json", params: { item_id: items(:rye).id }, as: :json
    end

    assert_response :success
    validate_json_schema :admin_menu_builder, @response.body
    assert_equal [ items(:classic).id, items(:donuts).id ].sort, menu.menu_items.pluck(:item_id).sort
    assert Item.exists?(items(:rye).id), "the item itself stays"
  end

  test "builder removes every item from this menu only" do
    menu = menus(:week2)

    assert_no_difference -> { menus(:week1).menu_items.count } do
      post "/admin/menus/#{menu.id}/remove_menu_items.json", as: :json
    end

    assert_response :success
    validate_json_schema :admin_menu_builder, @response.body
    assert_empty menu.menu_items.reload
    assert_empty JSON.parse(@response.body)["menuItems"]
  end

  test "open_for_orders sets current holiday menu" do
    menu = menus(:passover_2026)
    travel_to(Time.zone.parse("2026-04-01 10:00")) do
      post "/admin/menus/#{menu.id}/open_for_orders"
    end

    assert_redirected_to "/admin/menus/#{menu.id}"
    assert_equal menu.id, Setting.holiday_menu_id
    follow_redirect!
    assert_select ".flash_notice", text: /open for pre-orders/
  end

  test "open_for_orders rejects regular menu" do
    menu = menus(:week2)
    post "/admin/menus/#{menu.id}/open_for_orders"

    assert_redirected_to "/admin/menus/#{menu.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /only for holiday menus/
  end

  test "email_menu makes the menu current and queues the weekly email" do
    menu = menus(:week3)
    refile_menu(menu, Time.zone.now.week_id)

    assert_enqueued_jobs 1, only: SendWeeklyMenuJob do
      post "/admin/menus/#{menu.id}/email_menu"
    end

    assert_redirected_to "/admin/menus"
    assert menu.reload.current?
    follow_redirect!
    assert_select ".flash_notice", text: /was emailed to/
  end

  test "email_menu refuses a second send while the first is still going out" do
    menu = menus(:week3)
    refile_menu(menu, Time.zone.now.week_id)

    assert_enqueued_jobs 1, only: SendWeeklyMenuJob do
      post "/admin/menus/#{menu.id}/email_menu"
      assert_no_difference [ "ActiveAdmin::Comment.count", "ActivityEvent.count" ] do
        post "/admin/menus/#{menu.id}/email_menu"
      end
    end

    assert_redirected_to "/admin/menus/#{menu.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /already emailed|was emailed/
  end

  test "email_menu refuses holiday menus" do
    menu = menus(:passover_2026)

    travel_to(menu.latest_deadline - 1.day) do
      assert_no_enqueued_jobs only: SendWeeklyMenuJob do
        post "/admin/menus/#{menu.id}/email_menu"
      end
    end

    assert_redirected_to "/admin/menus/#{menu.id}"
    assert_nil menu.reload.emailed_at
    follow_redirect!
    assert_select ".flash_alert", text: /holiday/i
  end

  # A menu filed a week off from its pickups (11/8/2026: 11/12–11/14 filed as
  # 26w47): warn everywhere, and hold back the email button.
  def misfile(menu)
    refile_menu(menu, Time.zone.now.week_id)
    menu.update!(week_id: (Time.zone.now + 1.week).week_id)
    menu
  end

  test "show warns when the week doesn't match the pickup days and offers no email button" do
    menu = misfile(menus(:week3))
    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select ".week-mismatch", text: /filed under #{menu.week_id}.*#{Time.zone.now.week_id}/m
    assert_select "form[action='/admin/menus/#{menu.id}/email_menu']", count: 0
  end

  test "edit and index flag a menu whose week doesn't match its pickup days" do
    menu = misfile(menus(:week3))
    get "/admin/menus/#{menu.id}/edit"
    assert_select ".week-mismatch", text: /#{Time.zone.now.week_id}/
    get "/admin/menus"
    assert_select ".week-mismatch", text: /Pickups in #{Time.zone.now.week_id}/i
  end

  test "email_menu refuses a menu filed under another week than its pickups" do
    menu = misfile(menus(:week3))
    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      post "/admin/menus/#{menu.id}/email_menu"
    end
    assert_redirected_to "/admin/menus/#{menu.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /filed under/
  end

  # 11/7/2026: a blank menu took 26w46, so the next new menu silently defaulted
  # to 26w47.
  test "new menu form points out an empty draft holding a week" do
    draft = Menu.create!(name: "", week_id: Time.zone.now.week_id)
    get "/admin/menus/new"
    assert_response :success
    assert_select ".empty-drafts", text: /#{draft.week_id}/
    assert_select ".empty-drafts a[href='/admin/menus/#{draft.id}/edit']"
    assert_select "#menu_week_id option[value='#{draft.week_id}']", text: /empty draft ##{draft.id}/
  end

  # A stale "Email to N subscribers" button used to be a 500 (UncaughtThrowError).
  test "email_menu for a past week's menu is refused with a message" do
    menu = menus(:week3)
    refile_menu(menu, Time.zone.now.prev_week_id)

    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      post "/admin/menus/#{menu.id}/email_menu"
    end

    assert_redirected_to "/admin/menus/#{menu.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /current week's menu or future week's menu/
  end

  test "copy_from copies notes and menu items" do
    original = Menu.create!(
      name: "Copy Source",
      week_id: "26w20",
      menu_type: "regular",
      subscriber_note: "Source subscriber note",
      menu_note: "Source menu note",
      day_of_note: "Source day note"
    )
    original.pickup_days.create!(
      pickup_at: Time.zone.parse("2026-05-15 12:00"),
      order_deadline_at: Time.zone.parse("2026-05-13 22:00")
    )
    original.menu_items.create!(
      item: items(:classic),
      subscriber: true,
      marketplace: false,
      sort_order: 1
    )

    target = Menu.create!(name: "Copy Target", week_id: "26w21", menu_type: "regular")

    assert_difference("ActiveAdmin::Comment.count", 1) do
      post "/admin/menus/#{target.id}/copy_from",
        params: {
          original_menu_id: original.id,
          copy_subscriber_note: "1",
          copy_menu_note: "1",
          copy_day_of_note: "1"
        }
    end

    target.reload
    assert_redirected_to "/admin/menus/#{target.id}"
    assert_equal 1, target.menu_items.count
    assert_equal "Source subscriber note", target.subscriber_note
    assert_equal "Source menu note", target.menu_note
    assert_equal "Source day note", target.day_of_note
  end

  test "copy_from twice doesn't add the items a second time" do
    original, target = menus(:week1), Menu.create!(name: "Copy Target", week_id: "26w21", menu_type: "regular")
    post "/admin/menus/#{target.id}/copy_from", params: { original_menu_id: original.id }
    assert_no_difference [ "MenuItem.count", "PickupDay.count", "MenuItemPickupDay.count" ] do
      post "/admin/menus/#{target.id}/copy_from", params: { original_menu_id: original.id }
    end
    assert_redirected_to "/admin/menus/#{target.id}"
    assert_equal original.menu_items.pluck(:item_id).sort, target.menu_items.pluck(:item_id).sort
  end

  # A menu sends ~1,000 emails; listing them all made the page ~900 KB.
  test "the Emails panel shows the 10 most recent and links to the rest" do
    menu = menus(:week2)
    user = users(:kyle)
    12.times do |i|
      Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email",
                            subject: "Menu #{i}", sent_at: (i + 1).hours.ago, menu_id: menu.id)
    end

    get "/admin/menus/#{menu.id}"
    assert_response :success
    assert_select "[data-whats-new=menu-emails-recent]" do
      assert_select "tbody tr", 10
      assert_select "td", text: "Menu 0"
      assert_select "td", text: "Menu 11", count: 0
      assert_select "a[href=?]", "/admin/emails?#{{ q: { menu_id_eq: menu.id } }.to_query}", text: "Show all 12 emails"
    end
  end
end
