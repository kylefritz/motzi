require "test_helper"

class Admin::DashboardControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  def setup
    week1 = menus(:week1)
    week1.make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/dashboard"
    assert_response :success

    assert_equal 3, menus(:week1).orders.count

    assert_el_count 2, ".subscribers tbody tr", "users (subscribers & marketplace)"
    assert_el_count 2, ".sales tbody tr", "marketplace sales, credit sales"

    assert_el_count 1, "#what-to-bake-Thu"
    assert_el_count 3, "#what-to-bake-Thu .breads tbody tr", "two breads for adrian & kyle; plus 1 bakers choice; plus total"
    assert_el_count 1, "#what-to-bake-Sat"
    assert_el_count 2, "#what-to-bake-Sat .breads tbody tr", "bread for ljf"
  end

  test "dashboard merges same-date regular and holiday items into one table per day" do
    menus(:week_26w15).make_current!
    menus(:passover_2026).make_current!

    # Add Classic to the holiday order on Friday 9/25 too, so we verify quantities sum across menus
    orders(:kyle_passover).order_items.create!(
      item: items(:classic),
      pickup_day: pickup_days(:passover_fri),
      quantity: 3
    )

    get "/admin/dashboard"
    assert_response :success

    # One card per date, each with ONE combined table
    assert_el_count 1, "#what-to-bake-Fri"
    assert_el_count 1, "#what-to-bake-Sat"
    assert_el_count 1, "#what-to-bake-Fri .breads", "single combined table per date"

    # Fri: the weekly menu's items first (classic: 1 regular + 3 holiday = 4,
    # rye 1), then the holiday menu's (almond cake 1, matzo toffee 1), then total
    rows = document_root_element.css("#what-to-bake-Fri .breads tbody tr").map do |tr|
      tr.css("td").map { |td| td.text.strip }
    end
    assert_equal [
      [ "Classic", "4" ],
      [ "Rye Five Ways", "1" ],
      [ "Almond Cake", "1" ],
      [ "Matzo Toffee", "1" ],
      [ "TOTAL", "7" ]
    ], rows

    assert_select "#what-to-bake-Fri .what-to-bake-date", text: "Fri 9/25"
    assert_select "#what-to-bake-Fri .holiday-tag", 1
    assert_select "#what-to-bake-Fri a.what-to-bake-pickup-link[href=?]", "/admin/pickup_lists/2026-09-25"
    assert_select "#what-to-bake-Sat .what-to-bake-date", text: "Sat 9/26"
  end

  test "what to bake lists items in the menu's order, not by name, with Pay It Forward last" do
    menu = menus(:week1)
    # Menu order: Rye, Pumpkin, Classic (reverse of alphabetical)
    { rye: 0, pumpkin: 1, classic: 2 }.each do |item, position|
      mi = menu.menu_items.find_or_create_by!(item: items(item))
      mi.update!(sort_order: position)
    end
    thu = menu.pickup_days.min_by(&:pickup_at)
    order = menu.orders.create!(user: users(:jess))
    order.order_items.create!(item: items(:pay_it_forward), pickup_day: thu, quantity: 1)
    order.order_items.create!(item: items(:pumpkin), pickup_day: thu, quantity: 2)
    order.order_items.create!(item: items(:rye), pickup_day: thu, quantity: 1)

    get "/admin/dashboard"
    assert_response :success

    names = document_root_element.css("#what-to-bake-Thu .breads tbody tr").map { |tr| tr.at_css("td").text.strip }
    assert_equal [ "Rye Five Ways", "Pumpkin", "Classic" ], names & [ "Rye Five Ways", "Pumpkin", "Classic" ], "menu order"
    assert_equal [ "Pay it forward", "TOTAL" ], names.last(2), "Pay It Forward after the breads, then the total"
  end

  test "dashboard wraps multi-week holiday what-to-bake in a grid with unique ids and dates" do
    weekly = Menu.create!(name: "Weekly Menu 12/10 - 12/12", week_id: "31w49")
    weekly.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-10 15:00"), order_deadline_at: Time.zone.parse("2026-12-09 21:00"))
    weekly.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-11 15:00"), order_deadline_at: Time.zone.parse("2026-12-10 21:00"))
    weekly.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-12 10:00"), order_deadline_at: Time.zone.parse("2026-12-11 21:00"))
    weekly.make_current!

    holiday = Menu.create!(name: "Holiday Orders for 18th, 19th, and 23rd", week_id: "31w50", menu_type: :holiday)
    holiday.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-17 15:00"), order_deadline_at: Time.zone.parse("2026-12-15 21:00"))
    holiday.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-18 15:00"), order_deadline_at: Time.zone.parse("2026-12-16 21:00"))
    holiday.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-19 10:00"), order_deadline_at: Time.zone.parse("2026-12-17 21:00"))
    holiday.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-23 15:00"), order_deadline_at: Time.zone.parse("2026-12-21 21:00"))
    holiday.make_current!

    get "/admin/dashboard"
    assert_response :success

    assert_select ".panel#what-to-bake .what-to-bake-grid[style*='--bake-cols: 3']", 1
    cards = document_root_element.css(".what-to-bake-grid .what-to-bake-card")
    assert_equal 7, cards.size
    assert_equal %w[2026-12-10 2026-12-11 2026-12-12 2026-12-17 2026-12-18 2026-12-19 2026-12-23],
                 cards.map { |c| c["data-date"] }

    card_ids = cards.map { |c| c["id"] }
    assert_equal card_ids.uniq, card_ids, "repeated weekdays across weeks must have unique DOM ids"
    assert_equal %w[
      what-to-bake-Thu
      what-to-bake-Fri
      what-to-bake-Sat
      what-to-bake-Thu-2026-12-17
      what-to-bake-Fri-2026-12-18
      what-to-bake-Sat-2026-12-19
      what-to-bake-Wed
    ], card_ids

    dates = cards.map { |c| c.at_css(".what-to-bake-date").text.strip }
    assert_equal [ "Thu 12/10", "Fri 12/11", "Sat 12/12", "Thu 12/17", "Fri 12/18", "Sat 12/19", "Wed 12/23" ], dates
    assert_equal 4, document_root_element.css(".what-to-bake-card.what-to-bake-holiday").size
  end

  test "dashboard shows single table per day when no holiday menu" do
    menus(:week1).make_current!
    Setting.holiday_menu_id = nil

    get "/admin/dashboard"
    assert_response :success

    # Only one table per day card (no holiday)
    assert_el_count 1, "#what-to-bake-Thu .breads", "single table, no holiday"
  end

  test "dashboard orders and sales with holiday menu" do
    menus(:week_26w15).make_current!
    menus(:passover_2026).make_current!

    get "/admin/dashboard"
    assert_response :success

    # Orders table: Subscribers, Marketplace, Holiday
    # Fixtures: 4 subscribers (kyle, adrian, ljf, jess)
    #   kyle has order for week_26w15 → ordered=1, not_ordered=3
    #   0 marketplace orders (none have stripe_charge_amount)
    #   2 holiday orders: kyle_passover, ljf_passover
    rows = document_root_element.css(".subscribers tbody tr")
    assert_equal 3, rows.size, "subscribers + marketplace + holiday"

    # Columns: type(0), not_ordered(1), orders(2), credits(3), total(4)
    subscriber_cells = rows[0].css("td").map(&:text).map(&:strip)
    assert_equal "Subscribers", subscriber_cells[0]
    assert_equal "3", subscriber_cells[1], "not_ordered: adrian, ljf, jess"
    assert_equal "1", subscriber_cells[2], "ordered: kyle"
    assert_equal "2", subscriber_cells[3], "credits: kyle has classic(1) + rye(1) = 2"

    marketplace_cells = rows[1].css("td").map(&:text).map(&:strip)
    assert_equal "Marketplace", marketplace_cells[0]
    assert_equal "0", marketplace_cells[2], "no marketplace orders"
    assert_equal "0", marketplace_cells[3], "no marketplace credits"

    holiday_cells = rows[2].css("td").map(&:text).map(&:strip)
    assert_equal "Holiday", holiday_cells[0]
    assert_equal "2", holiday_cells[2], "ordered: kyle + ljf"
    assert_equal "3", holiday_cells[3], "credits: kyle almond_cake(1) + ljf matzo_toffee(1) + almond_cake(1) = 3"

    # Sales: two tables — regular (marketplace + credit sales) and holiday (marketplace only)
    sales_tables = document_root_element.css(".sales")
    assert_equal 2, sales_tables.size, "regular + holiday sales tables"

    regular_rows = sales_tables[0].css("tbody tr")
    assert_equal 2, regular_rows.size
    assert_equal "Market Place", regular_rows[0].css("td")[0].text.strip
    assert_equal "Credit Sales", regular_rows[1].css("td")[0].text.strip

    holiday_rows = sales_tables[1].css("tbody tr")
    assert_equal 1, holiday_rows.size, "marketplace only — credits are per-week, not per-menu"
    assert_equal "Market Place", holiday_rows[0].css("td")[0].text.strip
  end

  # ── "This week" tiles and charts (DashboardInsights; its own tests cover the numbers) ──

  def chart_data
    JSON.parse(css_select("#dashboard-chart-data").first.text)
  end

  test "this week tiles sit above what to bake and link to their panels" do
    get "/admin/dashboard"
    assert_response :success

    assert_select ".panel#this-week .dash-tile", minimum: 4
    assert_select "#tile-orders .glance-num", text: "3"
    assert_select "a#tile-requests[href='#special-requests'] .glance-num", text: "2", count: 1
    assert_select "a#tile-low-credit[href='#low-credit']"
    assert_select ".panel#special-requests"
    assert_select ".panel#low-credit"
    assert_select "#tile-holiday", count: 0
    assert_select "#tile-limits", count: 0

    ids = document_root_element.css(".panel[id], .column[id]").map { |el| el["id"] }
    assert_operator ids.index("this-week"), :<, ids.index("what-to-bake-Thu")
    assert_operator ids.index("what-to-bake-Thu"), :<, ids.index("order-pace"), "what to bake stays above the charts"
    assert_operator ids.index("credits"), :<, ids.index("new-website"), "tools stay below the baker content"
  end

  test "chart panels render with fixture data and no history" do
    get "/admin/dashboard"
    assert_response :success

    %w[chart-order-pace chart-pickup-days chart-credits].each do |id|
      assert_select "canvas##{id}", 1
    end
    assert_select "#weekly-orders .empty-state", 1, "one menu isn't a trend"
    assert_select "canvas#chart-weekly-orders", 0
    assert_select ".panel#holiday-pace", 0
    assert_select ".panel#limits", 0
    assert_select "#regulars .empty-state", 1
    assert_select "#drifting .empty-state", 1

    data = chart_data
    assert_equal %w[Sat Sun Mon Tue Wed Thu Fri], data["pace"]["labels"]
    assert_equal 3, data["pace"]["current"].last
    assert_equal [], data["pace"]["usual"], "no emailed menus before this one"
    assert_equal %w[Thu Sat], data["pickupDays"].map { |d| d["label"] }
    assert_equal 12, data["credits"].size
    assert_nil data["holiday"]
  end

  test "holiday menu adds a pre-order tile and chart" do
    menus(:week_26w15).make_current!
    menus(:passover_2026).make_current!

    get "/admin/dashboard"
    assert_response :success

    assert_select "a#tile-holiday.tone-holiday[href='#holiday-pace']" do
      assert_select ".glance-label", text: "Passover Specials 2026"
      assert_select ".glance-num", text: "2 pre-orders"
    end
    assert_select ".panel#holiday-pace canvas#chart-holiday-pace", 1
    assert_equal 2, chart_data["holiday"]["cumulative"].compact.last
  end

  test "regulars who haven't ordered are listed, with the usual pace on the chart" do
    regular = User.create!(first_name: "Rye", last_name: "Regular", email: "rye@motzi.test", receive_weekly_menu: true)
    week = Time.zone.parse("2026-10-10")
    current = Menu.create!(name: "this week", week_id: "31w50", emailed_at: week)
    current.pickup_days.create!(pickup_at: week + 5.days + 15.hours, order_deadline_at: week + 4.days + 21.hours)
    current.make_current!
    (1..4).each do |n|
      start = week - n.weeks
      past = Menu.create!(name: "past #{n}", week_id: "31w#{50 - n}", emailed_at: start)
      day = past.pickup_days.create!(pickup_at: start + 5.days + 15.hours, order_deadline_at: start + 4.days + 21.hours)
      order = regular.orders.create!(menu: past, created_at: start + 1.day)
      order.order_items.create!(item: items(:classic), pickup_day: day, quantity: 2)
    end

    get "/admin/dashboard", params: { as_of: "2026-10-13T10:00" }
    assert_response :success

    assert_select "#tile-regulars .glance-num", text: "1 of 1"
    assert_select "#regulars table.dash-members tbody tr", 1
    assert_select "#regulars table.dash-members a", text: "Rye Regular"
    assert_select "#tile-orders .glance-detail", text: /usually 1 by now/
    assert_select "#tile-cutoff .glance-num", text: "Wed 9pm"
    assert_select "canvas#chart-weekly-orders", 1

    data = chart_data
    assert_equal [ 0, 0, 0, 0, nil, nil, nil ], data["pace"]["current"]
    assert_equal 1, data["pace"]["usual"].last
    assert_equal [ { "label" => "Thu", "items" => 0, "usual" => 2 } ], data["pickupDays"]
    assert_equal 5, data["weekly"].size
  end

  test "sold out panel shows up when an item hits its limit" do
    menu_item_pickup_days(:w1_classic_thurs).update!(limit: 1)

    get "/admin/dashboard"
    assert_response :success

    assert_select "a#tile-limits.tone-danger[href='#limits']"
    assert_select ".panel#limits table.limits tbody tr", 1
    assert_select ".panel#limits td", text: "Sold out"
  end

  # ── Website traffic (DashboardTraffic; its own tests cover the numbers) ──

  def add_visit(started_at: 10.minutes.ago, **attrs)
    v = Ahoy::Visit.create!({ visit_token: SecureRandom.uuid, visitor_token: SecureRandom.uuid, started_at: started_at,
                              landing_page: "https://motzibread.com/menu?uid=abc123", device_type: "Mobile",
                              browser: "Mobile Safari", os: "iOS" }.merge(attrs))
    Ahoy::Event.create!(visit: v, name: "$view", time: started_at, properties: { page: "/menu" })
    v
  end

  test "traffic panel shows tiles, the daily chart and top lists" do
    add_visit
    add_visit(referring_domain: "l.instagram.com", landing_page: "https://motzibread.com/", device_type: "Desktop")

    get "/admin/dashboard"
    assert_response :success

    assert_select ".panel#traffic" do
      assert_select "#tile-traffic-now .glance-num", text: "2"
      assert_select "#tile-traffic-30d .glance-num", text: "2"
      assert_select "#tile-traffic-ordered .glance-num", text: "0.0%"
      assert_select "canvas#chart-traffic", 1
      assert_select "#traffic-source td.traffic-label", text: "Email"
      assert_select "#traffic-source td.traffic-label", text: "Instagram"
      assert_select "#traffic-landing td.traffic-label", text: "/menu"
      assert_select "#traffic-device td.traffic-label", count: 2
    end
    refute_match "uid=abc123", response.body, "member link tokens stay off the page"
    assert_equal 2, chart_data["traffic"].last["visits"]

    ids = document_root_element.css(".panel[id]").map { |el| el["id"] }
    assert_operator ids.index("credits"), :<, ids.index("traffic")
    assert_operator ids.index("traffic"), :<, ids.index("new-website")
  end

  test "traffic panel without visits says so and draws no chart" do
    get "/admin/dashboard"
    assert_response :success
    assert_select ".panel#traffic .empty-state", text: /No visits recorded/
    assert_select "#tile-traffic-30d .glance-num", text: "0"
    assert_select "canvas#chart-traffic", 0
    assert_equal [], chart_data["traffic"]
  end

  test "dashboard still renders when a version's whodunnit is not a user id" do
    # e.g. PaperTrail.request.whodunnit set to a script name in a console session
    PaperTrail::Version.create!(item_type: "Menu", item_id: menus(:week1).id, event: "update", whodunnit: "repair-script-2026-09-12")
    PaperTrail::Version.create!(item_type: "Menu", item_id: menus(:week1).id, event: "update", whodunnit: "999999")

    get "/admin/dashboard"
    assert_response :success
    assert_match "repair-script-2026-09-12", response.body
  end

  # Query-count guard (#378 item 9). Every dashboard panel should load in a
  # fixed number of queries regardless of how many subscribers, orders,
  # marketplace sales, credit purchases, comments, and new users exist. Take a
  # baseline with a few of each, add several more, and require the same count.
  #
  # The baseline size matters: "Recently updated content" preloads the latest
  # 20 PaperTrail versions' items with one query per distinct item_type. Four
  # rounds of activity (5 versions each: a user, two credits, two orders; line
  # items record no create version) fill that window with the same types the
  # growth step adds, so older fixture/setup versions (e.g. Setting) can't
  # fall out of the window and change the count.
  #
  # DASHBOARD_MAX_QUERIES: measured 50 on 2026-11-12, plus headroom (41 before
  # the "This week" tiles and charts, which add one aggregate query each: see
  # DashboardInsights). Measured 55 on 2026-12-10 after "Website traffic"
  # added its three aggregate queries (DashboardTraffic). Raise it
  # deliberately for a new panel; never to paper over growth.
  DASHBOARD_MAX_QUERIES = 58

  test "dashboard query count does not grow with orders, users, or credits" do
    add_dashboard_activity(4)

    get "/admin/dashboard" # warm up
    assert_response :success
    baseline = count_queries { get "/admin/dashboard" }
    assert_operator baseline, :<=, DASHBOARD_MAX_QUERIES

    add_dashboard_activity(6, offset: 4)

    assert_queries_count(baseline) { get "/admin/dashboard" }
    assert_response :success
    assert_match "guard note 8", response.body, "growth rows are rendered (Special Requests)"
  end

  def add_dashboard_activity(count, offset: 0)
    menu = menus(:week1)
    pickup_days = menu.pickup_days.to_a
    in_menu_week = Time.zone.from_week_id(menu.week_id) + 1.day
    bundle_credits = CreditBundle.pluck(:credits)

    count.times do |n|
      i = offset + n
      user = User.create!(first_name: "Guard#{i}", last_name: "Member", email: "guard#{i}@example.com",
                          receive_weekly_menu: true, mailing_list: i.even?)
      # "New Credits" panel (recent) and "Credit Sales" (bought during the menu week;
      # varied quantities so a per-purchase bundle lookup can't hide in the query cache)
      user.credit_items.create!(quantity: 1, memo: "guard")
      user.credit_items.create!(quantity: bundle_credits[i % bundle_credits.size], stripe_charge_amount: 20,
                                created_at: in_menu_week)
      # "Website traffic": a visit with a source and landing page that ordered
      visit = add_visit(referring_domain: "site#{i}.example.org", landing_page: "https://motzibread.com/page#{i}")
      # "Orders" + "Special Requests" + "What to bake"
      order = user.orders.create!(menu: menu, comments: "guard note #{i}", ahoy_visit_id: visit.id)
      pickup_days.each { |pd| order.order_items.create!(item: items(:classic), pickup_day: pd, quantity: 1) }
      # marketplace rows in "Orders" and "Sales"
      market = user.orders.create!(menu: menu, stripe_charge_amount: 10)
      market.order_items.create!(item: items(:rye), pickup_day: pickup_days.last, quantity: 1)
    end
  end

  test "new website panel shows the menu as the live homepage with a preview button" do
    Setting.homepage = "menu"
    get "/admin/dashboard"
    assert_response :success
    assert_select ".panel#new-website" do
      assert_select "*", text: /Menu \(live\)/
      assert_select "form[action=?] button", "/admin/dashboard/start_marketing_preview", text: /Preview new site/
      assert_select "a[href^='/admin/settings']"
    end
  ensure
    Setting.homepage = "menu"
  end

  test "new website panel shows the marketing site as live" do
    Setting.homepage = "marketing"
    get "/admin/dashboard"
    assert_select ".panel#new-website", text: /Marketing site \(live\)/
    assert_select ".panel#new-website a[href=?]", "/admin/settings/#{Setting.find_by!(var: 'homepage').id}"
  ensure
    Setting.homepage = "menu"
  end

  test "start preview sets only the current admin's flag and lands on the homepage" do
    post "/admin/dashboard/start_marketing_preview"
    assert_redirected_to "/"
    assert users(:kyle).reload.preview_marketing?
    refute users(:maya).reload.preview_marketing?
    refute users(:russell).reload.preview_marketing?
  end

  test "panel offers stop preview while previewing, and stop clears the flag" do
    users(:kyle).update!(preview_marketing: true)
    users(:maya).update!(preview_marketing: true)

    get "/admin/dashboard"
    assert_select ".panel#new-website form[action=?] button", "/admin/dashboard/stop_marketing_preview", text: /Stop preview/
    assert_select ".panel#new-website form[action=?]", "/admin/dashboard/start_marketing_preview", count: 0

    post "/admin/dashboard/stop_marketing_preview"
    assert_redirected_to "/admin/dashboard"
    refute users(:kyle).reload.preview_marketing?
    assert users(:maya).reload.preview_marketing?, "another admin's flag is untouched"
  end

  test "dashboard can enqueue queue demo job" do
    assert_enqueued_with(job: QueueDemoJob) do
      post "/admin/dashboard/enqueue_queue_demo"
    end

    assert_redirected_to "/admin/dashboard"
    follow_redirect!
    assert_select ".flash_notice", text: /Queued demo job/
  end
end
