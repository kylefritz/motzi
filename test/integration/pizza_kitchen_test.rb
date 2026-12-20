require "test_helper"

# Ezra's pizza kitchen at /admin/pizza (#489): who gets in, This week (copy
# last week, nights, pizzas, toppings), Tonight (86 switches, picked up),
# labels and past weeks.
class PizzaKitchenTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    @weekly = email_pizza_week_menu!
    travel_to Time.zone.parse("2026-12-09 10:00")
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  def teardown
    travel_back
  end

  def at(time, date = "2026-12-10")
    Time.zone.parse("#{date} #{time}")
  end

  # lines: [[item fixture, [modifier fixtures], quantity]]
  def place_order!(user:, time:, lines:, comments: nil, card: 30)
    order = @menu.orders.create!(user: user, comments: comments, pickup_slot_at: at(time),
                                 stripe_charge_amount: card, stripe_charge_id: card && "ch_#{SecureRandom.hex(4)}")
    lines.each do |item, modifier_names, quantity|
      order.order_items.create!(item: items(item), pickup_day: @day, quantity: quantity || 1,
                                modifier_ids: modifier_names.map { |m| modifiers(m).id })
    end
    order
  end

  # --- who gets in ---

  PAGES = [ "/admin/pizza", "/admin/pizza/tonight", "/admin/pizza/labels", "/admin/pizza/accounting" ].freeze

  test "a pizza chef and an admin see every page" do
    [ @chef, users(:kyle) ].each do |user|
      sign_in user
      PAGES.each do |path|
        get path
        assert_response :success, "#{user.email} on #{path}"
      end
      sign_out user
    end
  end

  test "a guest is sent to sign in and a member is turned away" do
    PAGES.each do |path|
      get path
      assert_redirected_to "/users/sign_in"
    end

    sign_in users(:ljf)
    PAGES.each do |path|
      get path
      assert_redirected_to "/"
    end

    modifier = modifiers(:pepperoni)
    post "/admin/pizza/weeks/#{@menu.id}/toppings/#{modifier.id}/toggle"
    assert_redirected_to "/"
    assert modifier.reload.available?, "a member can't 86 a topping"
  end

  test "a pizza chef doesn't get ActiveAdmin: /admin sends him to his kitchen" do
    sign_in @chef
    get "/admin/menus"
    assert_redirected_to "/admin/pizza"
  end

  test "the header links to the bakery admin only for someone who can get into it" do
    sign_in users(:kyle)
    get "/admin/pizza"
    assert_select ".pk-header a#pk-bakery-admin[href='/admin']", text: "Bakery admin →"
    sign_out users(:kyle)

    sign_in @chef
    get "/admin/pizza"
    assert_response :success
    assert_select "a#pk-bakery-admin", false, "a pizza chef can't use /admin, so no link to it"
  end

  test "only pre-order menus are reachable" do
    sign_in @chef
    get "/admin/pizza/weeks/#{menus(:week1).id}"
    assert_response :not_found
  end

  # --- CSRF is on ---

  test "writes need the CSRF token" do
    forgery_was = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    sign_in @chef
    modifier = modifiers(:pepperoni)
    toggle = "/admin/pizza/weeks/#{@menu.id}/toppings/#{modifier.id}/toggle"

    get "/admin/pizza/weeks/#{@menu.id}"
    token = css_select("meta[name='csrf-token']").first["content"]
    assert_select "form[action='#{toggle}'] input[name=authenticity_token]"
    post toggle, params: { authenticity_token: token }
    assert_response :see_other
    refute modifier.reload.available?

    # (Devise signs everyone out of a session that sends a bad token)
    post toggle
    assert_response :unprocessable_content
    refute modifier.reload.available?
  ensure
    ActionController::Base.allow_forgery_protection = forgery_was
  end

  test "every pizza kitchen controller with a write route verifies the CSRF token" do
    controllers = Rails.application.routes.routes.filter_map do |route|
      name = route.defaults[:controller]
      name if name&.start_with?("pizza/") && route.verb != "GET"
    end.uniq
    assert_operator controllers.size, :>=, 5

    unprotected = controllers.reject do |name|
      "#{name.camelize}Controller".constantize._process_action_callbacks.any? do |cb|
        cb.kind == :before && cb.filter == :verify_authenticity_token
      end
    end
    assert_empty unprotected
  end

  # --- This week ---

  test "This week shows the next pizza week with its nights, pizzas and toppings" do
    sign_in @chef
    get "/admin/pizza"
    assert_response :success

    assert_select ".pk-brand", "Pizza Mazone"
    assert_select ".pk-display", "Week of Dec 7"
    assert_select ".pk-stamp", "Live"
    assert_select "#days", /Thursday, Dec 10/
    assert_select "#days", /6:00–8:30p/
    assert_select "#days", /Thu 4p/
    assert_select "#days", /15 pickup times · room for 30 pies/
    assert_select "#pizzas", /Plain Red Pizza/
    assert_select "#pizzas .pk-tag", "Vegan"
    assert_select "#pizzas", /30 a night/
    assert_select "#toppings", /Pepperoni/
    assert_select "#toppings", /Limit: 3 per night · Thu 3 left/
    assert_select "#toppings", /On: Plain Red Pizza/
    assert_select "#toppings", /On: All pizzas/
  end

  test "the week card says Draft until the weekly menu is emailed, and Closed after the last deadline" do
    sign_in @chef
    @weekly.update!(emailed_at: nil)
    get "/admin/pizza/weeks/#{@menu.id}"
    assert_select ".pk-stamp", "Draft"
    assert_match "Goes live on its own when Motzi sends this week's menu. Have it ready by Saturday 2pm.", response.body

    @weekly.update!(emailed_at: Time.zone.now)
    travel_to at("17:00")
    get "/admin/pizza/weeks/#{@menu.id}"
    assert_select ".pk-stamp", "Closed"
  end

  test "create next week and copy last week into it" do
    sign_in @chef
    get "/admin/pizza/weeks/new"
    # The week picker's no-JS select: this week through 12 weeks out, readable
    # labels, next week picked, this week's pizza week taken.
    assert_select "select[name='week[week_id]'][data-week-picker][data-this-week='2026-12-06']" do
      assert_select "option", 13
      assert_select "option[selected][value='26w51'][data-sunday='2026-12-13']", "Sun Dec 13 – Sat Dec 19 · 26w51"
      assert_select "option[disabled][value='26w50'][data-reason='Already has a pizza week']",
                    "Sun Dec 6 – Sat Dec 12 · 26w50 (this week; pizza week)"
      assert_select "option[value='26w53'][data-sunday='2026-12-27']", "Sun Dec 27 – Sat Jan 2 · 26w53"
      assert_select "option[value='27w01'][data-sunday='2027-01-03']"
    end
    assert_select "script[src*='week_picker']"
    assert_select "input[name='week[name]'][value='Pizza Mazone']"

    post "/admin/pizza/weeks", params: { week: { week_id: "26w51", name: "Pizza Mazone" } }
    week = Menu.unscoped.preorder.find_by!(week_id: "26w51")
    assert_redirected_to "/admin/pizza/weeks/#{week.id}"
    follow_redirect!
    assert_select ".pk-stamp", "Draft"
    assert_select "form[action='/admin/pizza/weeks/#{week.id}/copy_last_week'] button", /Copy last week \(Dec 10\)/

    modifiers(:pepperoni).update!(available: false) # 86'd last week; a new week starts fresh
    post "/admin/pizza/weeks/#{week.id}/copy_last_week"
    assert_redirected_to "/admin/pizza/weeks/#{week.id}"

    week.reload
    assert_equal [ "Plain Red Pizza", "Sweet & Spicy Pizza" ], week.sorted_menu_items.map { |mi| mi.item.name }
    assert week.menu_items.all? { |mi| !mi.pay_what_you_can && mi.available }

    day = week.pickup_days.sole
    assert_equal [ at("18:00", "2026-12-17"), at("20:30", "2026-12-17"), at("16:00", "2026-12-17"), 10, 2 ],
                 [ day.pickup_at, day.pickup_end_at, day.order_deadline_at, day.slot_minutes, day.slot_capacity ]

    pepperoni = week.modifiers.find_by!(name: "Pepperoni")
    assert_equal [ 3, "night", true ], [ pepperoni.limit, pepperoni.limit_period, pepperoni.available ]
    assert_equal [ "Plain Red Pizza" ], pepperoni.menu_items.map { |mi| mi.item.name }
    basil = week.modifiers.find_by!(name: "Extra basil")
    assert_equal 2, basil.menu_items.count
    assert_equal week.id, pepperoni.menu_items.first.menu_id

    assert_no_difference "MenuItem.count" do
      post "/admin/pizza/weeks/#{week.id}/copy_last_week"
    end
    assert_equal "This week already has pizzas or toppings, so there's nothing to copy into.", flash[:alert]
  end

  test "a new week needs a week id like 26w51 that isn't taken" do
    sign_in @chef
    assert_no_difference "Menu.count" do
      post "/admin/pizza/weeks", params: { week: { week_id: "next week", name: "Pizza" } }
      assert_response :unprocessable_content
      post "/admin/pizza/weeks", params: { week: { week_id: "26w50", name: "Pizza" } }
      assert_response :unprocessable_content
    end
    # The form comes back with the picker, on the first free week.
    assert_select "select[name='week[week_id]'] option[selected][value='26w51']"
  end

  test "the new week picker starts on the first free week when the next one is out of range" do
    sign_in @chef
    Menu.create!(name: "Far off", week_id: "27w30", menu_type: "preorder")
    get "/admin/pizza/weeks/new"
    assert_select "select[name='week[week_id]'] option", 13
    assert_select "select[name='week[week_id]'] option[selected][value='26w51']"
  end

  # --- Days & times ---

  test "add, edit and remove a night" do
    sign_in @chef
    get "/admin/pizza/weeks/#{@menu.id}/days/new"
    assert_select "input[name='day[date]'][value='2026-12-12']", 1, "defaults to two days after the last night"
    assert_select "input[name='day[slot_minutes]'][value='10']"
    assert_select "input[name='day[slot_capacity]'][value='2']"

    assert_difference "@menu.pickup_days.count", 1 do
      post "/admin/pizza/weeks/#{@menu.id}/days", params: { day: {
        date: "2026-12-12", start_time: "17:00", end_time: "19:00", close_time: "15:00", close_days_before: "0",
        slot_minutes: "10", slot_capacity: "2"
      } }
    end
    saturday = @menu.pickup_days.last
    assert_equal [ at("17:00", "2026-12-12"), at("19:00", "2026-12-12"), at("15:00", "2026-12-12") ],
                 [ saturday.pickup_at, saturday.pickup_end_at, saturday.order_deadline_at ]
    follow_redirect!
    assert_select "#days", /12 pickup times · room for 24 pies/

    get "/admin/pizza/weeks/#{@menu.id}/days/#{saturday.id}/edit"
    assert_select "input[name='day[start_time]'][value='17:00']"

    patch "/admin/pizza/weeks/#{@menu.id}/days/#{saturday.id}", params: { day: {
      date: "2026-12-12", start_time: "17:00", end_time: "20:00", close_time: "18:00", close_days_before: "1",
      slot_minutes: "15", slot_capacity: "3"
    } }
    saturday.reload
    assert_equal [ at("20:00", "2026-12-12"), at("18:00", "2026-12-11"), 15, 3 ],
                 [ saturday.pickup_end_at, saturday.order_deadline_at, saturday.slot_minutes, saturday.slot_capacity ]

    patch "/admin/pizza/weeks/#{@menu.id}/days/#{saturday.id}", params: { day: {
      date: "2026-12-12", start_time: "19:00", end_time: "18:00", close_time: "15:00", close_days_before: "0",
      slot_minutes: "10", slot_capacity: "2"
    } }
    assert_response :unprocessable_content
    assert_match "End time must be after the start", response.body
    assert_equal at("17:00", "2026-12-12"), saturday.reload.pickup_at

    assert_difference "@menu.pickup_days.count", -1 do
      delete "/admin/pizza/weeks/#{@menu.id}/days/#{saturday.id}"
    end
  end

  test "a night with orders can't be removed" do
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [] ] ])
    sign_in @chef
    assert_no_difference "PickupDay.count" do
      delete "/admin/pizza/weeks/#{@menu.id}/days/#{@day.id}"
    end
    assert_match(/Can't delete/, flash[:alert])
  end

  # --- Pizzas ---

  test "add and edit a pizza" do
    sign_in @chef
    get "/admin/pizza/weeks/#{@menu.id}/pizzas/new"
    assert_select "input[name='pizza[credits]'][value='4']"
    assert_select "input[name='pizza[modifier_ids][]'][type=checkbox][checked]", 2, "every topping, to start"

    assert_difference [ "Item.count", "@menu.menu_items.count" ], 1 do
      post "/admin/pizza/weeks/#{@menu.id}/pizzas", params: { pizza: {
        name: "Carrot Cream", description: "Carrot, cream", price: "32", credits: "4", vegan: "1",
        modifier_ids: [ "", modifiers(:basil).id.to_s ]
      } }
    end
    item = Item.find_by!(name: "Carrot Cream")
    menu_item = @menu.menu_items.find_by!(item: item)
    assert_equal [ 32, 4, true ], [ item.price, item.credits, item.vegan ]
    refute menu_item.pay_what_you_can
    assert menu_item.available
    assert_equal [ modifiers(:basil) ], menu_item.modifiers.to_a

    patch "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}", params: { pizza: {
      name: "Carrot Cream", price: "34", credits: "5", vegan: "0", modifier_ids: [ "" ]
    } }
    assert_equal [ 34, 5, false ], [ item.reload.price, item.credits, item.vegan ]
    assert_empty menu_item.reload.modifiers

    assert_no_difference "Item.count" do
      post "/admin/pizza/weeks/#{@menu.id}/pizzas", params: { pizza: { name: "", price: "30", credits: "4" } }
    end
    assert_response :unprocessable_content
    assert_match "Name is needed", response.body
  end

  # --- Pizza photos ---

  def photo(name = "pizza.jpg", type = "image/jpeg")
    fixture_file_upload(name, type)
  end

  def edit_pizza(menu_item, **attrs)
    item = menu_item.item
    patch "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}", params: { pizza: {
      name: item.name, price: item.price.to_s, credits: item.credits.to_s, modifier_ids: [ "" ]
    }.merge(attrs) }
  end

  test "a chef adds a photo with a new pizza, replaces it and removes it" do
    sign_in @chef
    get "/admin/pizza/weeks/#{@menu.id}/pizzas/new"
    assert_select "form.pk-form[enctype='multipart/form-data']"
    assert_select "input[type=file][name='pizza[photo]'][accept='image/*']"
    assert_select "input[name='pizza[remove_photo]']", 0, "nothing to remove yet"

    post "/admin/pizza/weeks/#{@menu.id}/pizzas", params: { pizza: {
      name: "Carrot Cream", price: "32", credits: "4", photo: photo
    } }
    item = Item.find_by!(name: "Carrot Cream")
    menu_item = @menu.menu_items.find_by!(item: item)
    assert item.image.attached?
    assert_equal "carrot-cream.jpg", item.image.filename.to_s, "named after the pizza, not the upload"
    first_blob = item.image.blob

    follow_redirect!
    assert_select "#pizzas img.pk-thumb[alt='Carrot Cream']", 1
    assert_select "#pizzas img.pk-thumb[src*='/rails/active_storage/representations/']"

    get "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}/edit"
    assert_select "img.pk-photo[src*='/rails/active_storage/representations/']"
    assert_select "input[type=checkbox][name='pizza[remove_photo]']"

    edit_pizza(menu_item, photo: photo("bread-corn.jpg"))
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}#pizzas"
    refute_equal first_blob.id, item.reload.image.blob.id
    assert_equal file_fixture("bread-corn.jpg").binread, item.image.download
    assert_equal "carrot-cream.jpg", item.image.filename.to_s

    edit_pizza(menu_item, remove_photo: "1")
    refute item.reload.image.attached?
    follow_redirect!
    assert_select "#pizzas img.pk-thumb", 0
  end

  test "saving a pizza without touching the photo keeps it" do
    sign_in @chef
    menu_item = menu_items(:pizza_plain_red)
    menu_item.item.image.attach(photo)
    edit_pizza(menu_item, price: "31", remove_photo: "0")
    assert_equal 31, menu_item.item.reload.price
    assert menu_item.item.image.attached?
  end

  test "a photo that isn't a picture, or is over 10 MB, is turned away and the rest of the form stays" do
    sign_in @chef
    menu_item = menu_items(:pizza_plain_red)

    edit_pizza(menu_item, name: "Plain Red Pie", photo: photo("letterpress.pdf", "application/pdf"))
    assert_response :unprocessable_content
    assert_match "Photo needs to be a picture", response.body
    assert_select "input[name='pizza[name]'][value='Plain Red Pie']"
    refute menu_item.item.reload.image.attached?
    assert_equal "Plain Red Pizza", menu_item.item.name

    # a PDF that says it's a JPEG is still a PDF
    edit_pizza(menu_item, photo: photo("letterpress.pdf", "image/jpeg"))
    assert_response :unprocessable_content
    refute menu_item.item.reload.image.attached?

    big = Tempfile.new([ "big", ".jpg" ], binmode: true)
    big.write(file_fixture("pizza.jpg").binread)
    big.write("\0" * (Item::PHOTO_MAX_BYTES + 1))
    big.rewind
    assert_no_difference "Item.count" do
      post "/admin/pizza/weeks/#{@menu.id}/pizzas", params: { pizza: {
        name: "Huge Pie", price: "30", credits: "4", photo: Rack::Test::UploadedFile.new(big.path, "image/jpeg")
      } }
    end
    assert_response :unprocessable_content
    assert_match "Photo is too big", response.body
    assert_select "input[name='pizza[name]'][value='Huge Pie']"
  ensure
    big&.close!
  end

  test "a member or a guest can't upload a pizza photo" do
    menu_item = menu_items(:pizza_plain_red)
    edit_pizza(menu_item, photo: photo)
    assert_redirected_to "/users/sign_in"

    sign_in users(:ljf)
    get "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}/edit"
    assert_redirected_to "/"
    edit_pizza(menu_item, photo: photo)
    assert_redirected_to "/"
    refute menu_item.item.reload.image.attached?
  end

  test "switch a pizza off and on" do
    sign_in @chef
    menu_item = menu_items(:pizza_sweet_spicy)
    post "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}/toggle"
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}#pizzas"
    refute menu_item.reload.available
    follow_redirect!
    assert_select "#pizzas button[role=switch][aria-checked=false][aria-label='Offer Sweet & Spicy Pizza this week']"

    post "/admin/pizza/weeks/#{@menu.id}/pizzas/#{menu_item.id}/toggle"
    assert menu_item.reload.available
  end

  # --- Toppings ---

  test "add a topping for some pizzas, with a weekly limit" do
    sign_in @chef
    get "/admin/pizza/weeks/#{@menu.id}/toppings/new"
    assert_equal [ "No limit", "Per night", "Per week" ],
                 css_select("select[name='topping[limit_period]'] option").map { |o| o.text.strip }
    assert_select "select[name='topping[limit_period]'] option[selected]", "No limit"

    post "/admin/pizza/weeks/#{@menu.id}/toppings", params: { topping: {
      name: "Hot honey", price: "2", limit_period: "week", limit: "8",
      menu_item_ids: [ "", menu_items(:pizza_plain_red).id.to_s ]
    } }
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}#toppings"
    honey = @menu.modifiers.find_by!(name: "Hot honey")
    assert_equal [ 8, "week", true ], [ honey.limit, honey.limit_period, honey.available ]
    assert_equal [ menu_items(:pizza_plain_red) ], honey.menu_items.to_a
    follow_redirect!
    assert_select "#toppings", /Limit: 8 per week · 8 left this week/
  end

  test "a limited topping needs a number; No limit drops it" do
    sign_in @chef
    pepperoni = modifiers(:pepperoni)

    patch "/admin/pizza/weeks/#{@menu.id}/toppings/#{pepperoni.id}", params: { topping: {
      name: "Pepperoni", price: "3", limit_period: "night", limit: "", menu_item_ids: [ menu_items(:pizza_sweet_spicy).id ]
    } }
    assert_response :unprocessable_content
    assert_match "must be more than 0 for a per-night limit", response.body
    pepperoni.reload
    assert_equal [ 3, "night" ], [ pepperoni.limit, pepperoni.limit_period ]
    assert_equal [ menu_items(:pizza_plain_red) ], pepperoni.menu_items.to_a, "its pizzas didn't change either"

    patch "/admin/pizza/weeks/#{@menu.id}/toppings/#{pepperoni.id}", params: { topping: {
      name: "Pepperoni", price: "3.5", limit_period: "", limit: "7", menu_item_ids: [ menu_items(:pizza_plain_red).id ]
    } }
    pepperoni.reload
    assert_equal [ nil, nil, 3.5 ], [ pepperoni.limit, pepperoni.limit_period, pepperoni.price ]
  end

  test "a topping on an order can't be removed" do
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [ :pepperoni ] ] ])
    sign_in @chef
    assert_no_difference "Modifier.count" do
      delete "/admin/pizza/weeks/#{@menu.id}/toppings/#{modifiers(:pepperoni).id}"
    end
    assert_match "Switch it off to 86 it instead", flash[:alert]

    assert_difference "Modifier.count", -1 do
      delete "/admin/pizza/weeks/#{@menu.id}/toppings/#{modifiers(:basil).id}"
    end
  end

  # --- Tonight ---

  test "Tonight lists pickups by time with pies, notes, phone and how they paid" do
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [ :pepperoni ], 1 ], [ :sweet_spicy, [], 1 ] ],
                 comments: "no basil please", card: 63)
    place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: nil)

    sign_in @chef
    get "/admin/pizza/tonight"
    assert_response :success
    assert_select "h1", "Thursday, Dec 10"
    assert_select ".pk-stat", /3\s+pies booked of 30/
    assert_select ".pk-stat", /4p\s+online orders close/
    assert_select "a[href=?]", "/admin/pizza/labels?day=#{@day.id}", text: "Print labels (3 pies)"

    slots = css_select(".pk-slot")
    assert_equal 15, slots.size
    assert_match(/6:00p.*0 of 2 booked.*Open: walk-ins can take it/m, slots[0].text)
    assert_match(/6:10p.*2 of 2 booked.*Laura Flamm.*Plain Red Pizza \+ Pepperoni.*Sweet & Spicy Pizza.*Note: no basil please.*Paid by card \$63\.00/m, slots[1].text)
    assert_match(/6:30p.*1 of 2 booked.*Kyle Fritz.*Paid with 4 credits/m, slots[3].text)
    # circles for the spots at each time: filled booked, empty open
    assert_equal %w[true true], css_select(slots[1], "circle").map { |c| c["data-booked"] }
    assert_equal %w[true false], css_select(slots[3], "circle").map { |c| c["data-booked"] }
    assert_select "a[href='tel:5551234567']", "555-123-4567"

    assert_select "#stock", /Pepperoni\s+2 of 3 left tonight/
    assert_select "#stock", /Extra basil\s+No limit/
    assert_select "#stock", /Plain Red Pizza\s+2 booked tonight/
  end

  test "Picked up toggles" do
    order = place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [], 2 ] ])
    sign_in @chef

    post "/admin/pizza/orders/#{order.id}/picked_up", params: { day_id: @day.id }
    assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}#order-#{order.id}"
    assert_equal Time.zone.now, order.reload.picked_up_at
    follow_redirect!
    assert_select ".pk-stat", /2\s+picked up/
    assert_select "#order-#{order.id} button[aria-pressed=true]", "✓ Picked up"

    post "/admin/pizza/orders/#{order.id}/picked_up", params: { day_id: @day.id }
    assert_nil order.reload.picked_up_at
  end

  test "the kitchen moves an order into a full time, past the online limit" do
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [], 2 ] ])
    order = place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: nil)
    sign_in @chef

    get "/admin/pizza/tonight"
    assert_select "#order-#{order.id} select[name=pickup_slot_at] option[selected]", /6:30p · 1 open/
    assert_select "#order-#{order.id} select[name=pickup_slot_at] option", /6:10p · full/

    assert_enqueued_emails 1 do
      patch "/admin/pizza/orders/#{order.id}/pickup_time", params: { pickup_slot_at: at("18:10").iso8601, email: "1" }
    end
    assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}#order-#{order.id}"
    assert_equal at("18:10"), order.reload.pickup_slot_at
    follow_redirect!
    assert_select ".pk-flash", "Moved Kyle F. to 6:10p (3 pies, 1 over). We emailed them the new time."

    slot = css_select(".pk-slot")[1]
    assert_match(/6:10p.*3 of 2 booked.*1 over.*Laura Flamm.*Kyle Fritz/m, slot.text)
    assert_equal %w[true true over], css_select(slot, "circle").map { |c| c["data-booked"] }
    assert_select "#order-#{order.id} option[selected]", /6:10p · 1 over/
    # online, the time stays full
    assert_equal 0, @day.slots_with_remaining.find { |s| s[:at] == at("18:10") }[:remaining]
  end

  test "moving without the email box sends nothing" do
    order = place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: nil)
    sign_in @chef
    assert_no_enqueued_emails do
      patch "/admin/pizza/orders/#{order.id}/pickup_time", params: { pickup_slot_at: at("18:00").iso8601 }
    end
    assert_equal at("18:00"), order.reload.pickup_slot_at
    follow_redirect!
    assert_select ".pk-flash", "Moved Kyle F. to 6:00p."
  end

  test "a move must be to one of the night's pickup times" do
    order = place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: nil)
    sign_in @chef
    [ at("18:05").iso8601, at("18:10", "2026-12-11").iso8601, "", "soon" ].each do |time|
      patch "/admin/pizza/orders/#{order.id}/pickup_time", params: { pickup_slot_at: time }
      assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}#order-#{order.id}"
      assert_equal "Pick one of the night's pickup times.", flash[:alert]
      assert_equal at("18:30"), order.reload.pickup_slot_at
    end
  end

  test "only the kitchen moves pizza orders, and never a bread order" do
    order = place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: nil)
    sign_in users(:ljf)
    patch "/admin/pizza/orders/#{order.id}/pickup_time", params: { pickup_slot_at: at("18:00").iso8601 }
    assert_equal at("18:30"), order.reload.pickup_slot_at

    sign_in @chef
    patch "/admin/pizza/orders/#{orders(:kyle_week1).id}/pickup_time", params: { pickup_slot_at: at("18:00").iso8601 }
    assert_response :not_found
  end

  test "a moved order's confirmation isn't taken for a duplicate" do
    order = place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: nil)
    before = ConfirmationMailer.order_email_dedup_key(order)
    order.update!(pickup_slot_at: at("18:00"))
    refute_equal before, ConfirmationMailer.order_email_dedup_key(order)
  end

  test "86 from Tonight goes back to Tonight" do
    sign_in @chef
    pepperoni = modifiers(:pepperoni)
    post "/admin/pizza/weeks/#{@menu.id}/toppings/#{pepperoni.id}/toggle", params: { day_id: @day.id }
    assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}#stock"
    refute pepperoni.reload.available
    follow_redirect!
    assert_select "#stock", /Pepperoni\s+86’d · shows as out/
  end

  test "a regular menu's order can't be marked picked up here" do
    sign_in @chef
    order = orders(:kyle_week1)
    post "/admin/pizza/orders/#{order.id}/picked_up"
    assert_response :not_found
  end

  # --- Labels ---

  test "labels: one per pie, on each sheet size" do
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [ :pepperoni, :basil ], 2 ] ], comments: "extra crispy")
    place_order!(user: users(:jess), time: "18:40", lines: [ [ :sweet_spicy, [], 1 ] ])
    sign_in @chef

    { nil => [ "5163", 10 ], "5163" => [ "5163", 10 ], "5164" => [ "5164", 6 ], "5162" => [ "5162", 14 ], "9999" => [ "5163", 10 ] }.each do |sheet, (id, _per)|
      get "/admin/pizza/labels", params: { day: @day.id, sheet: sheet }.compact
      assert_response :success
      assert_select ".pk-sheet.pk-sheet-#{id}", 1
      assert_select ".pk-label", 3
    end

    get "/admin/pizza/labels", params: { day: @day.id }
    labels = css_select(".pk-label").map { |l| l.text.squish }
    assert_equal "6:10p Thu 12/10 Pie 1 of 2 Laura F. Plain Red Pizza + Pepperoni, Extra basil Note: extra crispy", labels[0]
    assert_match "Pie 2 of 2", labels[1]
    assert_equal "6:40p Thu 12/10 Pie 1 of 1 Jess S. Sweet & Spicy Pizza No toppings", labels[2]
    assert_select ".pk-label-note-long", 0

    assert_equal [ "Avery 5163 (2 × 4 in, 10/sheet)", "Avery 5164 (3⅓ × 4 in, 6/sheet)", "Avery 5162 (1⅓ × 4 in, 14/sheet)" ],
                 css_select("select[name=sheet] option").map { |o| o.text.strip }
    assert_select "select[name=sheet] option[selected]", "Avery 5163 (2 × 4 in, 10/sheet)"
    assert_match "Using a different label sheet? Ask Kyle to add it.", response.body
    assert_match "grid-auto-rows: 2.0in", response.body
    assert_match "column-gap: 0.1875in", response.body
  end

  # Ask Kyle #2: a long note overflowed the 2" label and pushed the name off it.
  test "labels: a long note gets the smaller, clamped style" do
    note = "It's a birthday, so please cut it into 12 small slices instead of 8, and no basil on half. Thank you!"
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [], 1 ] ], comments: note)
    sign_in @chef
    get "/admin/pizza/labels", params: { day: @day.id }
    assert_select ".pk-label-note.pk-label-note-long", text: "Note: #{note}"
    assert_select ".pk-label-top .pk-label-count", "Pie 1 of 1"
  end

  test "labels fill a new sheet after the last one is full" do
    6.times { |i| place_order!(user: users(:ljf), time: "18:#{i}0", lines: [ [ :plain_red, [], 2 ] ]) }
    sign_in @chef
    get "/admin/pizza/labels", params: { day: @day.id, sheet: "5164" }
    assert_select ".pk-sheet", 2
    assert_select ".pk-label", 12
  end

  # Ezra's labels printed with the page's URL on them and off the label
  # sheet, so they print from a PDF: no browser header, no scaling.
  def labels_pdf(**params)
    get "/admin/pizza/labels.pdf", params: { day: @day.id, **params }
    assert_response :success
    assert_equal "application/pdf", response.media_type
    PDF::Reader.new(StringIO.new(response.body))
  end

  test "labels print from a PDF the size of the sheet, one label per pie" do
    6.times { |i| place_order!(user: users(:ljf), time: "18:#{i}0", lines: [ [ :plain_red, [ :pepperoni ], 2 ] ], comments: "extra crispy 🍕") }
    sign_in @chef
    { "5163" => 2, "5164" => 2, "5162" => 1 }.each do |sheet, pages|
      pdf = labels_pdf(sheet: sheet)
      assert_equal pages, pdf.page_count, sheet
      assert_equal [ 0, 0, 612, 792 ], pdf.pages.first.attributes[:MediaBox], "US letter"
      text = pdf.pages.map(&:text).join("\n")
      assert_equal 12, text.scan("Laura F.").size
      assert_equal 6, text.scan("PIE 2 OF 2").size
      assert_match(/6:50p/, text)
      assert_match(/\+ Pepperoni/, text)
      assert_match(/Note: extra crispy\s*$/, text, "an emoji the font can't draw is left out")
      assert_no_match(/http|motzibread/, text)
    end
    assert_includes response.body.b, "/PrintScaling /None"
    get "/admin/pizza/labels", params: { day: @day.id }
    assert_select "a[href=?]", "/admin/pizza/labels.pdf?day=#{@day.id}&sheet=5163", "Open labels to print (2 sheets)"
    assert_select "#print-help", /Avery 5163.*Actual size/m
  end

  test "labels: each one starts at its place on the sheet, and long text stays inside it" do
    note = "It's a birthday, so please cut it into 12 small slices instead of 8, and no basil on half. " * 6
    11.times { |i| place_order!(user: users(:ljf), time: "18:00", lines: [ [ :plain_red, [ :pepperoni, :basil ], 1 ] ], comments: note) }
    sign_in @chef
    PizzaKitchen::SHEETS.each do |id, sheet|
      runs = labels_pdf(sheet: id).pages.first.runs(merge: false)
      spots = runs.map do |run|
        col, x = ((run.x / 72.0) - sheet[:left]).divmod(sheet[:h_pitch])
        row, y = (11 - (run.y / 72.0) - sheet[:top]).divmod(sheet[:v_pitch])
        assert_operator x + (run.width / 72.0), :<=, sheet[:width], "#{id}: #{run.text} runs off the side"
        assert_operator y, :<=, sheet[:height] - 0.05, "#{id}: #{run.text} runs off the bottom"
        [ row, col ]
      end
      assert_equal [ sheet[:per_sheet], 11 ].min, spots.uniq.size, id
    end
  end

  test "a test sheet draws the label outlines, with or without orders" do
    sign_in @chef
    assert_match(/Test sheet: Avery 5164/, labels_pdf(test: 1, sheet: "5164").pages.first.text)

    get "/admin/pizza/labels.pdf", params: { day: @day.id }
    assert_redirected_to "/admin/pizza/labels?day=#{@day.id}&sheet=5163"
    sign_out @chef
    get "/admin/pizza/labels.pdf", params: { day: @day.id }
    assert_not_equal 200, response.status
  end

  # --- Accounting ---

  # A $30 Plain Red with $3 pepperoni by card, and two $30 Sweet & Spicy with
  # 8 credits: $90 of pizza + $3 of toppings = $93; 10% to Motzi is $9.30.
  def place_accounting_orders!
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [ :pepperoni ], 1 ] ], card: 33)
    place_order!(user: users(:kyle), time: "18:30", lines: [ [ :sweet_spicy, [], 2 ] ], card: nil)
    travel_to at("21:00")
  end

  def ledger(id)
    css_select("##{id} tr").map { |tr| tr.css("th, td").map { |c| c.text.squish }.join(" ") }
  end

  test "accounting totals pies and toppings by type, the cut and the payout" do
    place_accounting_orders!
    sign_in @chef
    get "/admin/pizza/accounting"
    assert_response :success
    assert_select ".pk-tab[aria-current=page]", text: "Accounting"
    assert_select "h1", text: "Week of Dec 7"

    assert_equal [ "Pizzas Pies Each Total", "Plain Red Pizza 1 $30.00 $30.00",
                   "Sweet & Spicy Pizza 2 $30.00 $60.00", "Pizzas $90.00" ], ledger("pizzas")
    assert_equal [ "Toppings Count Each Total", "Pepperoni 1 $3.00 $3.00", "Toppings $3.00" ], ledger("toppings")
    assert_equal [ "Sales $93.00", "Paid by card $33.00", "Paid with credits (8 credits) $60.00",
                   "Motzi's cut (10%) −$9.30", "Payout to the chef $83.70" ], ledger("payout")
    assert_select "#cut", 0, "only admins change the cut"
  end

  test "accounting math" do
    place_accounting_orders!
    a = PizzaKitchen.accounting(@menu)
    assert_equal [ 2, 3, 8 ], [ a.orders, a.pies, a.credits_spent ]
    assert_equal [ 90, 3, 93, 33, 60, 33 ], [ a.pizza_total, a.topping_total, a.sales, a.by_card, a.by_credits, a.charged ]
    assert_equal [ 10, BigDecimal("9.30"), BigDecimal("83.70") ], [ a.cut_percent, a.cut, a.payout ]
  end

  test "accounting says varied when a pizza sold at more than one price" do
    place_order!(user: users(:ljf), time: "18:10", lines: [ [ :plain_red, [], 1 ] ], card: 30)
    items(:plain_red).update!(price: 32)
    place_order!(user: users(:kyle), time: "18:30", lines: [ [ :plain_red, [], 1 ] ], card: 32)

    line = PizzaKitchen.accounting(@menu).pizzas.sole
    assert_equal [ 2, nil, 62 ], [ line.count, line.each_price, line.total ]
  end

  test "accounting pages by week" do
    earlier = Menu.create!(name: "Pizza Mazone", week_id: "26w48", menu_type: "preorder")
    later = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    sign_in @chef

    get "/admin/pizza/accounting", params: { week: @menu.id }
    assert_select "a[rel=prev][href=?]", "/admin/pizza/accounting?week=#{earlier.id}"
    assert_select "a[rel=next][href=?]", "/admin/pizza/accounting?week=#{later.id}"

    get "/admin/pizza/accounting", params: { week: earlier.id }
    assert_select "a[rel=prev]", 0
    assert_select "p", text: "No orders this week."

    get "/admin/pizza/accounting", params: { week: menus(:week1).id }
    assert_response :not_found, "only pizza weeks"
  end

  test "accounting opens on the newest week that has started" do
    Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder") # no nights yet
    travel_to at("19:00")
    sign_in @chef
    get "/admin/pizza/accounting"
    assert_select "h1", text: "Week of Dec 7"
  end

  test "Past weeks moved to Accounting" do
    sign_in @chef
    get "/admin/pizza/past"
    assert_redirected_to "/admin/pizza/accounting"
  end

  test "an admin changes this week's cut and, if asked, the default for new weeks" do
    place_accounting_orders!
    sign_in users(:kyle)
    get "/admin/pizza/accounting"
    assert_select "#cut input[name='accounting[motzi_cut_percent]'][value='10']"

    patch "/admin/pizza/accounting/#{@menu.id}", params: { accounting: { motzi_cut_percent: "15", default: "0" } }
    assert_redirected_to "/admin/pizza/accounting?week=#{@menu.id}"
    assert_equal 15, @menu.reload.motzi_cut_percent
    assert_equal 10, Setting.pizza_motzi_cut_percent, "this week only"
    follow_redirect!
    assert_includes ledger("payout"), "Motzi's cut (15%) −$13.95"
    assert_includes ledger("payout"), "Payout to the chef $79.05"

    patch "/admin/pizza/accounting/#{@menu.id}", params: { accounting: { motzi_cut_percent: "12.5", default: "1" } }
    assert_equal 12.5, Setting.pizza_motzi_cut_percent
    assert_equal BigDecimal("12.5"), Menu.create!(name: "Pizza", week_id: "26w52", menu_type: "preorder").motzi_cut_percent
    assert_equal BigDecimal("12.5"), @menu.reload.motzi_cut_percent

    patch "/admin/pizza/accounting/#{@menu.id}", params: { accounting: { motzi_cut_percent: "120" } }
    assert_equal "The cut should be a percent from 0 to 100.", flash[:alert]
  ensure
    Setting.pizza_motzi_cut_percent = 10
  end

  test "a pizza week keeps its cut when the default changes later" do
    week = Menu.create!(name: "Pizza", week_id: "26w52", menu_type: "preorder")
    assert_equal 10, week.motzi_cut_percent
    Setting.pizza_motzi_cut_percent = 20
    assert_equal 10, week.reload.motzi_cut_percent
    assert_nil Menu.create!(name: "Bread", week_id: "26w52").motzi_cut_percent, "bread menus have no cut"
  ensure
    Setting.pizza_motzi_cut_percent = 10
  end

  test "a pizza chef can't change the cut" do
    sign_in @chef
    patch "/admin/pizza/accounting/#{@menu.id}", params: { accounting: { motzi_cut_percent: "0" } }
    assert_response :forbidden
    assert_nil @menu.reload.motzi_cut_percent
  end

  test "the kitchen's tabs are Menu, Prep, Orders and Accounting" do
    sign_in @chef
    get "/admin/pizza"
    assert_equal %w[Menu Prep Orders Accounting], css_select(".pk-tab").map { |a| a.text.strip }
  end

  # --- the shared week picker ---

  test "every tab has the week picker, and the tabs keep the week you picked" do
    later = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    later.pickup_days.create!(pickup_at: at("18:00", "2026-12-17"), pickup_end_at: at("20:30", "2026-12-17"),
                              order_deadline_at: at("16:00", "2026-12-17"), slot_minutes: 10, slot_capacity: 2)
    sign_in @chef

    { "/admin/pizza/weeks/#{later.id}" => "/admin/pizza/weeks/%d",
      "/admin/pizza/prep?week=#{later.id}" => "/admin/pizza/prep?week=%d",
      "/admin/pizza/tonight?week=#{later.id}" => "/admin/pizza/tonight?week=%d",
      "/admin/pizza/accounting?week=#{later.id}" => "/admin/pizza/accounting?week=%d" }.each do |page, option|
      get page
      assert_response :success, page
      assert_select "#pk-week-select option[selected][value=?]", format(option, later.id)
      assert_select "#pk-week-select option[value=?]", format(option, @menu.id), { text: /Week of Dec 7 \(26w50\)/ }, page
      assert_equal [ "/admin/pizza/weeks/#{later.id}", "/admin/pizza/prep?week=#{later.id}",
                     "/admin/pizza/tonight?week=#{later.id}", "/admin/pizza/accounting?week=#{later.id}" ],
                   css_select(".pk-tab").map { |a| a["href"] }, page
    end
  end

  test "Orders for a picked week opens that week's night" do
    later = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    night = later.pickup_days.create!(pickup_at: at("18:00", "2026-12-17"), pickup_end_at: at("20:30", "2026-12-17"),
                                      order_deadline_at: at("16:00", "2026-12-17"), slot_minutes: 10, slot_capacity: 2)
    sign_in @chef
    get "/admin/pizza/tonight", params: { week: later.id }
    assert_select "h1", text: night.pickup_at.strftime("%A, %b %-d")

    empty = Menu.create!(name: "Pizza Mazone", week_id: "26w52", menu_type: "preorder")
    get "/admin/pizza/tonight", params: { week: empty.id }
    assert_redirected_to "/admin/pizza/weeks/#{empty.id}"
    assert_equal "No pizza nights that week. Add one under Days & times.", flash[:alert]
  end

  test "another week than the one being worked on says so and offers the way back" do
    later = Menu.create!(name: "Pizza Mazone", week_id: "26w51", menu_type: "preorder")
    sign_in @chef

    get "/admin/pizza/accounting", params: { week: @menu.id }
    assert_select "#pk-other-week", 0, "the week being worked on"

    get "/admin/pizza/accounting", params: { week: later.id }
    assert_select "#pk-other-week", text: /Later week: this isn't the week you're working on/
    assert_select "#pk-other-week a[href=?]", "/admin/pizza/accounting?week=#{@menu.id}", text: "Go to the week of Dec 7 →"

    earlier = Menu.create!(name: "Pizza Mazone", week_id: "26w48", menu_type: "preorder")
    get "/admin/pizza/weeks/#{earlier.id}"
    assert_select "#pk-other-week", text: /Earlier week/
    assert_select "#pk-other-week a[href=?]", "/admin/pizza/weeks/#{@menu.id}"
  end

  test "the kitchen moved from /pizza/admin to /admin/pizza; old links still land" do
    sign_in @chef
    get "/pizza/admin"
    assert_redirected_to "/admin/pizza"
    get "/pizza/admin/tonight?day=#{@day.id}"
    assert_redirected_to "/admin/pizza/tonight?day=#{@day.id}"
    get "/pizza/admin/weeks/#{@menu.id}"
    assert_redirected_to "/admin/pizza/weeks/#{@menu.id}"
  end

  # --- /admin ---

  test "an admin grants pizza chef in ActiveAdmin and finds the kitchen from the menu" do
    sign_in users(:kyle)
    user = users(:ljf)
    get "/admin/users/#{user.id}/edit"
    assert_select "input[type=checkbox][name='user[pizza_chef]']"

    patch "/admin/users/#{user.id}", params: { user: { pizza_chef: "1" } }
    assert user.reload.pizza_chef?

    get "/admin/users/#{user.id}"
    assert_select ".status_tag", /pizza chef/i

    get "/admin/menus/#{@menu.id}"
    assert_select "a#pizza-kitchen-link[href='/admin/pizza/weeks/#{@menu.id}']"
  end
end
