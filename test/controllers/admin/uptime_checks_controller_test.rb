require "test_helper"

class Admin::UptimeChecksControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    sign_in users(:kyle)
  end

  test "get index" do
    UptimeCheck.create!(target: "menu", url: "https://probe.test/menu.json", status: 200, latency_ms: 120, up: true, checked_at: 1.hour.ago)
    UptimeCheck.create!(target: "menu", url: "https://probe.test/menu.json", status: 503, latency_ms: 40, up: false, checked_at: 30.minutes.ago)

    get "/admin/uptime_checks"

    assert_response :success
    assert_match "120ms", @response.body
    assert_match "503", @response.body
  end

  # The activity feed's uptime cell links here with the day and the day after
  # (app/admin/activity_feed.rb). Fixed dates in the app's zone, so the window
  # doesn't depend on the machine's clock or zone.
  test "uptime grid cell links to checks filtered by day" do
    travel_to Time.zone.parse("2026-12-10 12:00") do
      check = ->(at, latency) { UptimeCheck.create!(target: "menu", url: "https://probe.test/menu.json", status: 200, latency_ms: latency, up: true, checked_at: Time.zone.parse(at)) }
      check.call("2026-12-08 15:00", 111)
      check.call("2026-12-09 15:00", 222)
      check.call("2026-12-11 15:00", 333)

      get "/admin/uptime_checks", params: { q: { checked_at_gteq: "2026-12-09", checked_at_lteq: "2026-12-10" } }
    end

    assert_response :success
    assert_select "td.col-latency", text: "222ms"
    assert_select "td.col-latency", text: "111ms", count: 0
    assert_select "td.col-latency", text: "333ms", count: 0
  end
end
