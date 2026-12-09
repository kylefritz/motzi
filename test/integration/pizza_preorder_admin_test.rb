require "test_helper"

# The admin side of pizza night (#449): setup, toppings, slots, the pickup
# list, the weekly email block and the jobs that leave pre-orders alone.
class PizzaPreorderAdminTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    travel_to Time.zone.parse("2026-12-09 10:00")
    Setting.preorders_public = true # launched; the hidden gate is tested in pizza_preorder_gate_test.rb
  end

  def teardown
    Setting.preorders_public = false
    travel_back
  end

  def place_order!(user:, at:, lines:, comments: nil)
    order = @menu.orders.create!(user: user, comments: comments, pickup_slot_at: Time.zone.parse("2026-12-10 #{at}"),
                                 stripe_charge_amount: 30, stripe_charge_id: "ch_#{SecureRandom.hex(4)}")
    lines.each do |item, modifier_names|
      order.order_items.create!(item: items(item), pickup_day: @day,
                                modifier_ids: modifier_names.map { |m| modifiers(m).id })
    end
    order
  end

  test "the menu page shows setup and Ezra's pickup list, by time" do
    place_order!(user: users(:jess), at: "18:40", lines: [ [ :sweet_spicy, [] ] ])
    place_order!(user: users(:ljf), at: "18:10", lines: [ [ :plain_red, [ :pepperoni ] ] ], comments: "no basil please")

    sign_in users(:kyle)
    get "/admin/menus/#{@menu.id}"
    assert_response :success

    assert_select "#preorder-setup", /every 10 min, 2 per slot/
    assert_select "#preorder-setup", /Pepperoni/
    assert_select "#preorder-setup", /2 of 3 left/

    assert_select "#preorder-pickup-list", /2 orders, 2 pizzas, \$60\.00 paid/
    rows = css_select("#preorder-pickup-table tbody tr").map(&:text)
    assert_equal 2, rows.size
    assert_match(/6:10pm.*Laura Flamm.*Plain Red Pizza \+ Pepperoni.*no basil please/m, rows.first)
    assert_match(/6:40pm.*Sweet & Spicy Pizza/m, rows.last)
  end

  test "the pickup day page lists toppings" do
    place_order!(user: users(:ljf), at: "18:10", lines: [ [ :plain_red, [ :pepperoni, :basil ] ] ])
    sign_in users(:kyle)
    get "/admin/pickup_days/#{@day.id}"
    assert_response :success
    assert_match "Plain Red Pizza + Pepperoni, Extra basil", response.body
  end

  test "admin adds a topping for some pizzas" do
    sign_in users(:kyle)
    get "/admin/modifiers/new", params: { modifier: { menu_id: @menu.id } }
    assert_response :success
    assert_select "input[type=checkbox][name='modifier[menu_item_ids][]']", 2

    post "/admin/modifiers", params: { modifier: {
      menu_id: @menu.id, name: "Hot honey", price: "2", limit: "8",
      menu_item_ids: [ menu_items(:pizza_plain_red).id ]
    } }
    assert_redirected_to "/admin/menus/#{@menu.id}#preorder-setup"
    honey = Modifier.find_by!(name: "Hot honey")
    assert_equal [ menu_items(:pizza_plain_red) ], honey.menu_items.to_a
    assert_equal 8, honey.limit
  end

  test "admin sets a pickup day's time slots" do
    sign_in users(:kyle)
    get "/admin/pickup_days/#{@day.id}/edit"
    assert_response :success

    patch "/admin/pickup_days/#{@day.id}", params: { pickup_day: {
      pickup_end_at: "2026-12-10T21:00", slot_minutes: "15", slot_capacity: "3"
    } }
    assert_redirected_to "/admin/menus/#{@menu.id}#preorder-setup"
    @day.reload
    assert_equal [ 15, 3 ], [ @day.slot_minutes, @day.slot_capacity ]
    assert_equal 12, @day.slot_times.size
  end

  test "slots need all three settings" do
    @day.slot_capacity = nil
    refute @day.valid?
    @day.slot_capacity = 2
    @day.pickup_end_at = @day.pickup_at
    refute @day.valid?
  end

  test "the menu form has the pre-order settings" do
    sign_in users(:kyle)
    get "/admin/menus/#{@menu.id}/edit"
    assert_response :success
    assert_select "option[value=preorder]"
    assert_select "input[name='menu[opens_at]'][value='2026-12-08T12:00']"

    patch "/admin/menus/#{@menu.id}", params: { menu: { opens_at: "2026-12-08T13:00", max_per_order: "3" } }
    @menu.reload
    assert_equal Time.zone.parse("2026-12-08 13:00"), @menu.opens_at
    assert_equal 3, @menu.max_per_order
  end

  test "pre-order menus aren't emailed or made current by hand" do
    assert_raises(Menu::PublishError) { @menu.publish_to_subscribers! }
    assert_raises(RuntimeError) { @menu.make_current! }
  end

  test "the weekly menu email for that week has a pre-order block" do
    regular = Menu.create!(name: "Week of 12/7", week_id: "26w49")
    regular.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-11 15:00"), order_deadline_at: Time.zone.parse("2026-12-09 22:00"))

    email = MenuMailer.with(user: users(:kyle), menu: regular).weekly_menu_email
    [ email.html_part, email.text_part ].each do |part|
      body = part.body.to_s
      assert_includes body, "Pizza Mazone"
      assert_includes body, "Thursday 12/10, pickup 6:00pm–8:30pm."
      assert_includes body, "/pizza"
    end

    other_week = MenuMailer.with(user: users(:kyle), menu: menus(:week2)).weekly_menu_email
    refute_includes other_week.text_part.body.to_s, "Pizza Mazone"
  end

  test "/menu links to the pre-order while it's open" do
    menus(:week2).make_current!
    get "/menu"
    assert_select "#preorder-banner a[href='/pizza']"

    travel_to Time.zone.parse("2026-12-10 17:00") do
      get "/menu"
      assert_select "#preorder-banner", 0, "closed: no banner"
    end
  end

  test "reminder jobs skip pre-order menus" do
    Setting.automated_reminder_emails = true
    place_order!(user: users(:ljf), at: "18:10", lines: [ [ :plain_red, [] ] ])

    travel_to Time.zone.parse("2026-12-10 10:30") do
      assert_no_emails { SendDayOfReminderJob.perform_now }
    end
    travel_to Time.zone.parse("2026-12-10 14:00") do
      assert_no_emails { SendHaventOrderedReminderJob.perform_now }
    end
  ensure
    Setting.automated_reminder_emails = false
  end
end
