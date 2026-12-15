require "test_helper"

# What to make: the pizza kitchen's prep list at /admin/pizza/prep, the 86
# switches on it, its print view, and the pizza cards it puts on the admin
# dashboard's What to bake grid. Counting is PizzaKitchen.prep_for_days.
class PizzaPrepTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    @menu = menus(:pizza_night)
    @thu = pickup_days(:pizza_thu)
    @bread = email_pizza_week_menu!
    travel_to Time.zone.parse("2026-12-09 10:00")
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", pizza_chef: true)
  end

  def teardown
    travel_back
  end

  def add_friday!
    @menu.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-11 18:00"),
                              pickup_end_at: Time.zone.parse("2026-12-11 20:30"),
                              order_deadline_at: Time.zone.parse("2026-12-11 16:00"),
                              slot_minutes: 10, slot_capacity: 2)
  end

  # lines: [[item fixture, [modifier fixtures], quantity]]
  def place_order!(user:, day: @thu, lines:)
    order = @menu.orders.create!(user: user, pickup_slot_at: day.pickup_at, stripe_charge_amount: 30,
                                 stripe_charge_id: "ch_#{SecureRandom.hex(4)}")
    lines.each do |item, modifier_names, quantity|
      order.order_items.create!(item: items(item), pickup_day: day, quantity: quantity,
                                modifier_ids: modifier_names.map { |m| modifiers(m).id })
    end
    order
  end

  def pizza(prep, name) = prep.pizzas.find { |p| p.name == name }
  def topping(prep, name) = prep.toppings.find { |t| t.name == name }

  # --- counting ---

  test "counts pies per pizza and per topping across orders, with quantity" do
    place_order!(user: users(:ljf), lines: [ [ :plain_red, [ :pepperoni ], 2 ], [ :sweet_spicy, [], 1 ] ])
    place_order!(user: users(:adrian), lines: [ [ :plain_red, [ :pepperoni, :basil ], 1 ] ])

    prep = PizzaKitchen.prep_for_days([ @thu ]).first
    assert_equal 4, prep.pies
    assert_equal PizzaKitchen.day_room(@thu), prep.room
    assert_equal [ [ "Plain Red Pizza", 3 ], [ "Sweet & Spicy Pizza", 1 ] ].sort, prep.pizzas.map { |p| [ p.name, p.count ] }.sort
    assert_equal 3, topping(prep, "Pepperoni").count
    assert_equal 1, topping(prep, "Extra basil").count
    assert_equal 0, topping(prep, "Pepperoni").remaining, "3 per night, 3 used"
    assert_equal "3 per night · 0 left", topping(prep, "Pepperoni").stock_label
    assert_equal "no limit", topping(prep, "Extra basil").stock_label
  end

  test "a topping on no pies is still listed; night and week limits count the right nights" do
    fri = add_friday!
    modifiers(:basil).update!(limit: 5, limit_period: "week")
    place_order!(user: users(:ljf), lines: [ [ :plain_red, [ :pepperoni, :basil ], 2 ] ])
    place_order!(user: users(:adrian), day: fri, lines: [ [ :sweet_spicy, [ :basil ], 1 ] ])

    thu, fri_prep = PizzaKitchen.prep_for_days([ @thu, fri ])

    assert_equal 2, topping(thu, "Pepperoni").count
    assert_equal 1, topping(thu, "Pepperoni").remaining, "per night: Thursday's 2 of 3"
    assert_equal 0, topping(fri_prep, "Pepperoni").count, "listed on Friday with no pies"
    assert_equal 3, topping(fri_prep, "Pepperoni").remaining, "Friday's own 3"

    assert_equal 2, topping(thu, "Extra basil").count
    assert_equal 1, topping(fri_prep, "Extra basil").count
    assert_equal 2, topping(thu, "Extra basil").remaining, "per week: 5 less 3 across both nights"
    assert_equal 2, topping(fri_prep, "Extra basil").remaining
    assert_equal "5 per week · 2 left", topping(fri_prep, "Extra basil").stock_label

    assert_equal 0, pizza(fri_prep, "Plain Red Pizza").count
    assert_equal 1, fri_prep.pies
  end

  test "prep for more nights costs no more queries" do
    fri = add_friday!
    place_order!(user: users(:ljf), lines: [ [ :plain_red, [ :pepperoni ], 1 ] ])
    count = ->(days) do
      n = 0
      counter = ->(*, payload) { n += 1 unless payload[:name] == "SCHEMA" || payload[:cached] }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { PizzaKitchen.prep_for_days(days) }
      n
    end
    one = count.call([ @thu.reload ])
    two = count.call([ @thu.reload, fri.reload ])
    assert_equal one, two
  end

  # --- the page ---

  test "a pizza chef and an admin get the page; a member and a guest don't" do
    [ @chef, users(:kyle) ].each do |user|
      sign_in user
      get "/admin/pizza/prep"
      assert_response :success, user.email
      sign_out user
    end

    get "/admin/pizza/prep"
    assert_redirected_to "/users/sign_in"

    sign_in users(:ljf)
    get "/admin/pizza/prep"
    assert_redirected_to "/"
  end

  test "one card per night this week and next, with pies, toppings, total and links" do
    fri = add_friday!
    place_order!(user: users(:ljf), lines: [ [ :plain_red, [ :pepperoni ], 2 ] ])
    sign_in @chef

    get "/admin/pizza/prep"
    assert_response :success
    assert_select ".pk-tab[aria-current=page]", text: "Prep"
    assert_select "section.pk-prep", 2
    assert_select "#night-#{@thu.id}" do
      assert_select ".pk-prep-date", text: "Thu 12/10"
      assert_select "[data-testid=prep-pies]", text: "2 of #{PizzaKitchen.day_room(@thu)}"
      assert_select "[data-testid=prep-pizzas] .pk-prep-row[data-name='Plain Red Pizza'] [data-testid=prep-count]", text: "2"
      assert_select "[data-testid=prep-pizzas] .pk-prep-row[data-name='Sweet & Spicy Pizza'] [data-testid=prep-count]", text: "0"
      assert_select "[data-testid=prep-total] .pk-prep-count", text: "2"
      assert_select "[data-testid=prep-toppings] .pk-prep-row[data-name=Pepperoni] [data-testid=prep-stock]", text: /3 per night · 1 left/
      assert_select "[data-testid=prep-toppings] .pk-prep-row[data-name='Extra basil'] [data-testid=prep-count]", text: "0"
      assert_select "a[href=?]", "/admin/pizza/tonight?day=#{@thu.id}", text: "Orders"
      assert_select ".pk-switch", 4, "a switch per pizza and topping"
    end
    assert_select "#night-#{fri.id} .pk-prep-date", text: "Fri 12/11"
  end

  test "Prep lists the nights of the week in the week picker, and only that week" do
    later = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    sign_in @chef

    get "/admin/pizza/prep", params: { week: later.id }
    assert_select "section.pk-prep", 0
    assert_select ".pk-card", text: /No pizza nights this week yet/
    assert_select ".pk-card a[href=?]", "/admin/pizza/weeks/#{later.id}", text: "Add a night under Menu"

    get "/admin/pizza/prep"
    assert_select "section.pk-prep", 1, "the week being worked on"
    assert_select "#pk-week-select option[selected][value=?]", "/admin/pizza/prep?week=#{@menu.id}"
  end

  # --- 86 ---

  test "86 from What to make switches it off for everyone and comes back to the card" do
    sign_in @chef
    pepperoni = modifiers(:pepperoni)
    back = "/admin/pizza/prep#night-#{@thu.id}"

    post "/admin/pizza/weeks/#{@menu.id}/toppings/#{pepperoni.id}/toggle", params: { return_to: back }
    assert_redirected_to back
    assert_not pepperoni.reload.available?

    menu_item = menu_items(:pizza_plain_red)
    post "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}/toggle", params: { return_to: back }
    assert_redirected_to back
    assert_not menu_item.reload.available?

    get "/admin/pizza/prep"
    assert_select ".pk-prep-row[data-name=Pepperoni] .pk-strike", text: "Pepperoni"
    assert_select ".pk-prep-row[data-name=Pepperoni] .pk-switch[aria-checked=false]"
    assert_select ".pk-prep-row[data-name='Plain Red Pizza'] .pk-danger", text: /Off/

    # the same as 86-ing it from Tonight
    get "/admin/pizza/tonight?day=#{@thu.id}"
    assert_select "#stock .pk-strike", text: "Pepperoni"

    post "/admin/pizza/weeks/#{@menu.id}/toppings/#{pepperoni.id}/toggle", params: { return_to: back }
    assert pepperoni.reload.available?, "and back on"
  end

  test "return_to only goes back to kitchen pages" do
    sign_in @chef
    pepperoni = modifiers(:pepperoni)
    [ "https://evil.example.com/admin/pizza", "//evil.example.com/admin/pizza", "/admin/pizzax",
      "/admin/dashboard", "/admin/pizza/prep\r\nX-Evil: 1", "javascript:alert(1)" ].each do |bad|
      post "/admin/pizza/weeks/#{@menu.id}/toppings/#{pepperoni.id}/toggle", params: { return_to: bad }
      assert_redirected_to "/admin/pizza/weeks/#{@menu.id}#toppings", bad.inspect
    end
  end

  # --- print ---

  test "the print view has the lists without switches" do
    place_order!(user: users(:ljf), lines: [ [ :plain_red, [ :pepperoni ], 1 ] ])
    sign_in @chef

    get "/admin/pizza/prep?print=1"
    assert_response :success
    assert_select "body.pk-print-view"
    assert_select "section.pk-prep", 1
    assert_select ".pk-switch", 0
    assert_select "button[onclick='window.print()']", text: "Print"

    get "/admin/pizza/prep?print=1&day=#{@thu.id}"
    assert_select "section.pk-prep#night-#{@thu.id}", 1
  end

  # --- admin dashboard ---

  test "the dashboard shows pizza nights in their own section, apart from the bread" do
    bread = @bread
    bread.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-10 15:00"), order_deadline_at: Time.zone.parse("2026-12-09 21:00"))
    bread.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-12 10:00"), order_deadline_at: Time.zone.parse("2026-12-11 21:00"))
    bread.make_current!
    Setting.holiday_menu_id = nil
    place_order!(user: users(:ljf), lines: [ [ :plain_red, [ :pepperoni ], 2 ], [ :sweet_spicy, [ :basil ], 1 ] ])

    sign_in users(:kyle)
    get "/admin/dashboard"
    assert_response :success

    bread_cards = document_root_element.css("#what-to-bake .what-to-bake-grid > div").map { |c| c["id"] }
    assert_equal %w[what-to-bake-Thu what-to-bake-Sat], bread_cards, "no pizza in the bread list"
    assert_select "#what-to-bake .what-to-bake-pizza", 0

    assert_select ".panel.what-to-make-pizza-panel#what-to-make-pizza > h3", text: "What to make: Pizza"
    pizza_cards = document_root_element.css("#what-to-make-pizza .what-to-bake-grid > div").map { |c| c["id"] }
    assert_equal %w[what-to-make-pizza-2026-12-10], pizza_cards

    panel_ids = document_root_element.css(".panel[id]").map { |p| p["id"] }
    assert_equal panel_ids.index("what-to-bake") + 1, panel_ids.index("what-to-make-pizza"), "pizza sits right under the bread"

    assert_select "#what-to-make-pizza-2026-12-10" do
      assert_select ".what-to-bake-date", text: "Thu 12/10"
      assert_select ".pizza-tag", text: "Pizza"
      rows = css_select(".pizzas tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
      assert_equal [ [ "Plain Red Pizza", "2" ], [ "Sweet & Spicy Pizza", "1" ], [ "TOTAL", "3 of #{PizzaKitchen.day_room(@thu)}" ] ], rows
      toppings = css_select(".pizza-toppings tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
      assert_equal [ [ "Pepperoni", "2" ], [ "Extra basil", "1" ] ], toppings
      assert_select "a[href=?]", "/admin/pizza/prep?week=#{@menu.id}#night-#{@thu.id}", text: "Open in kitchen →"
      assert_select ".pk-switch, form", 0, "no 86 switches on the dashboard"
    end
  end
end
