require "test_helper"

class DashboardTrafficTest < ActiveSupport::TestCase
  # A Wednesday afternoon in the bakery's time zone.
  NOW = Time.zone.parse("2026-12-09 15:00")

  def traffic
    DashboardTraffic.new(now: NOW)
  end

  # A visit whose page ran Ahoy's JavaScript (one $view event), unless
  # viewed: false. Defaults look like a member on a phone typing the URL.
  def visit(at:, visitor: SecureRandom.hex(8), viewed: true, page: "/menu", **attrs)
    v = Ahoy::Visit.create!({
      visit_token: SecureRandom.uuid, visitor_token: visitor, started_at: at,
      landing_page: "https://motzibread.com/menu", device_type: "Mobile", browser: "Mobile Safari", os: "iOS",
      user_agent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148"
    }.merge(attrs))
    Ahoy::Event.create!(visit: v, name: "$view", time: at, properties: { page: page }) if viewed
    v
  end

  def member
    @member ||= User.create!(first_name: "Rye", last_name: "Member", email: "rye@motzi.test")
  end

  test "counts people only: no scanners, bots, uptime check, staff or test accounts" do
    real = visit(at: NOW - 1.hour, user: member)
    visit(at: NOW - 1.hour, viewed: false, landing_page: "https://motzibread.com/config.json") # scanner: no JS
    visit(at: NOW - 1.hour, user_agent: "Mozilla/5.0 (compatible; Googlebot/2.1)")
    visit(at: NOW - 1.hour, user_agent: "Mozilla/5.0 (X11; Linux x86_64) HeadlessChrome/131.0.0.0")
    visit(at: NOW - 1.hour, user_agent: "Ruby") # UptimeProbe (Net::HTTP)
    visit(at: NOW - 1.hour, user_agent: "Mozlila/5.0 (Linux; Android 7.0; SM-G892A)")
    visit(at: NOW - 1.hour, user: users(:kyle))   # admin
    visit(at: NOW - 1.hour, user: users(:jess))   # @example.com
    house = User.create!(first_name: "Motzi", last_name: "House", email: "house@motzi.test")
    house.update_columns(id: 279)
    visit(at: NOW - 1.hour, user_id: 279)

    s = traffic.summary
    assert_equal 1, s[:today_visits]
    assert_equal 1, s[:d30_visits]
    assert_equal [ { label: "Phone", count: 1, share: 1.0 } ], traffic.top(:device)
    assert real.persisted?
  end

  test "windows: right now, today against yesterday at this time, 7 and 30 days against the ones before" do
    regular = "regular-browser"
    visit(at: NOW - 10.minutes, visitor: regular)
    visit(at: NOW - 5.hours, visitor: regular)              # today, same visitor
    visit(at: NOW - 1.day - 2.hours, visitor: "yesterday")  # yesterday, before this time
    visit(at: NOW - 1.day + 2.hours, visitor: "late")       # yesterday, after this time of day
    visit(at: NOW - 10.days)
    visit(at: NOW - 40.days)
    visit(at: NOW - 61.days)                                # outside every window

    s = traffic.summary
    assert_equal 1, s[:now_visits]
    assert_equal 2, s[:today_visits]
    assert_equal 1, s[:today_visitors]
    assert_equal 1, s[:yesterday_visits], "yesterday only counts up to the same time of day"
    assert_equal 4, s[:d7_visits]
    assert_equal 3, s[:d7_visitors]
    assert_equal 1, s[:p7_visits]
    assert_equal 5, s[:d30_visits]
    assert_equal 1, s[:p30_visits]
  end

  test "visits that ordered come from orders.ahoy_visit_id" do
    ordered = visit(at: NOW - 2.days, user: member)
    visit(at: NOW - 3.days)
    visit(at: NOW - 3.days)
    visit(at: NOW - 4.days)
    member.orders.create!(menu: menus(:week1), ahoy_visit_id: ordered.id, created_at: NOW - 2.days)

    tile = traffic.tiles.find { |t| t[:key] == "traffic-ordered" }
    assert_equal 1, traffic.summary[:d30_ordered]
    assert_equal "25%", tile[:value]
    assert_equal "1 of 4 visits, last 30 days", tile[:detail]
    assert_nil tile[:delta], "nothing to compare against"
  end

  test "daily: one row per day for 30 days, zero-filled, in local days" do
    visit(at: NOW - 1.hour, visitor: "a")
    visit(at: NOW - 2.hours, visitor: "a")
    visit(at: Time.zone.parse("2026-12-08 23:30"), visitor: "b") # late evening stays on 12/8 locally

    days = traffic.daily
    assert_equal 30, days.size
    assert_equal "11/10", days.first[:label]
    assert_equal({ label: "12/9", visits: 2, visitors: 1 }, days.last)
    assert_equal({ label: "12/8", visits: 1, visitors: 1 }, days[-2])
    assert_equal 0, days.first[:visits]
  end

  test "top lists: sources, landing pages without query strings, pages viewed" do
    visit(at: NOW - 1.hour, landing_page: "https://motzibread.com/menu?uid=WxhnmO") # menu email link
    visit(at: NOW - 1.hour, referring_domain: "com.google.android.gm")
    visit(at: NOW - 1.hour, referring_domain: "l.instagram.com", landing_page: "https://motzibread.com/")
    visit(at: NOW - 1.hour, utm_source: "ig")
    visit(at: NOW - 1.hour, referring_domain: "www.google.com")
    visit(at: NOW - 1.hour, referring_domain: "motzibread.herokuapp.com")
    visit(at: NOW - 1.hour, referring_domain: "www.commongrainalliance.org", page: "/about",
          device_type: "Desktop", browser: "Firefox", os: "Windows")

    sources = traffic.top(:source).to_h { |r| [ r[:label], r[:count] ] }
    assert_equal({ "Email" => 2, "Instagram" => 2, "Direct" => 1, "Search" => 1, "commongrainalliance.org" => 1 }, sources)

    landing = traffic.top(:landing).map { |r| r[:label] }
    assert_equal [ "/menu", "/" ], landing
    refute landing.any? { |l| l.include?("uid=") }, "member link tokens never reach the dashboard"

    pages = traffic.top(:page)
    assert_equal [ "/menu", "/about" ], pages.map { |r| r[:label] }
    assert_in_delta 6.0 / 7, pages.first[:share]

    assert_equal [ "Phone", "Desktop" ], traffic.top(:device).map { |r| r[:label] }
    assert_equal "Firefox", traffic.top(:browser).last[:label]
  end

  test "top lists keep the top #{DashboardTraffic::TOP}" do
    8.times { |i| visit(at: NOW - 1.hour, referring_domain: "site#{i}.example.org") }
    assert_equal DashboardTraffic::TOP, traffic.top(:source).size
  end

  test "tiles compare with the period before, quietly when the numbers are small" do
    25.times { |i| visit(at: NOW - 3.days, visitor: "now#{i}") }
    20.times { |i| visit(at: NOW - 10.days, visitor: "before#{i}") }
    visit(at: NOW - 1.hour)
    visit(at: NOW - 1.day - 1.hour)
    visit(at: NOW - 1.day - 2.hours)

    tiles = traffic.tiles.index_by { |t| t[:key] }
    assert_equal "1", tiles["traffic-today"][:value]
    assert_equal "2 yesterday by this time", tiles["traffic-today"][:delta]
    assert_equal "28", tiles["traffic-7d"][:value]
    assert_equal "up 40% on the 7 days before", tiles["traffic-7d"][:delta]
    assert_equal "ok", tiles["traffic-7d"][:tone]
    assert_nil tiles["traffic-30d"][:delta], "nothing recorded the 30 days before"
  end

  test "change wording" do
    assert_nil DashboardTraffic.change(5, 0, "x")
    assert_equal "down 25% on x", DashboardTraffic.change(30, 40, "x")
    assert_equal "same as x", DashboardTraffic.change(40, 40, "x")
    assert_equal "3 x", DashboardTraffic.change(9, 3, "x")
  end
end
