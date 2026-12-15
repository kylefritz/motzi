require "test_helper"
require "open3"
require_relative "../support/fixture_helpers"

class FixtureHelpersInitializerTest < ActiveSupport::TestCase
  # Regression for #426: `bin/rails db:fixtures:load` boots the app without
  # test_helper, so the fixture ERB helpers (`this_week`) must come from the
  # initializer. Render a fixture that uses them in a fresh development process.
  test "fixtures render without test_helper" do
    script = <<~RUBY
      require "./config/environment"
      require "active_record/fixtures"
      require "active_record/fixture_set/render_context"
      rows = ActiveRecord::FixtureSet::File.open("test/fixtures/active_admin_comments.yml", &:to_a)
      puts "rows=\#{rows.size}"
    RUBY
    out, status = Open3.capture2e(
      { "RAILS_ENV" => "development", "DISABLE_SPRING" => "1" },
      "ruby", "-e", script, chdir: Rails.root.to_s
    )

    assert status.success?, out
    assert_match(/^rows=[1-9]/, out)
  end
end

class FixtureHelpersThisWeekTest < ActiveSupport::TestCase
  include FixtureHelpers

  UTC = ActiveSupport::TimeZone["UTC"]

  # 2026-12-13 is a Sunday; its week (26w51) is labelled from 9am that day.
  test "this_week never stamps a row in the future early on a Sunday" do
    travel_to Time.zone.parse("2026-12-13 03:00") do
      assert_equal "26w51", Time.zone.now.week_id

      [ 0, 1.hour, 3.days ].each do |ago|
        stamped = UTC.parse(this_week(ago))
        assert_operator stamped, :<=, Time.zone.now, "this_week(#{ago.inspect}) is in the future"
        assert_equal "26w51", stamped.in_time_zone.week_id, "this_week(#{ago.inspect}) left the current week"
      end
    end
  end

  test "this_week goes back `ago` within the week and stops at its start" do
    travel_to Time.zone.parse("2026-12-16 12:00") do # Wednesday
      assert_equal Time.zone.parse("2026-12-16 10:00"), UTC.parse(this_week(2.hours))
      assert_equal Time.zone.from_week_id("26w51"), UTC.parse(this_week(30.days))
    end
  end
end
