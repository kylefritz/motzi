# Helpers available inside fixture ERB. config/initializers/fixture_helpers.rb
# includes them whenever fixtures load (tests and `bin/rails db:fixtures:load`).
#
# Admin dashboards (activity feed, uptime, error events) default to the
# current week, so ops fixtures have to land in it or those pages only ever
# render their empty state. That's how the Dyno Memory OpenStruct crash
# (error_events #2312) shipped.
module FixtureHelpers
  # `ago` before now, but never before the start of the current week, so rows
  # stay in the week the dashboards show whatever day the suite runs.
  #
  # from_week_id is 9am Sunday, but the week starts at midnight: between
  # 00:00 and 08:59 ET on a Sunday that 9am is still ahead, so the floor is
  # never later than now (rows must not be stamped in the future).
  def this_week(ago = 0)
    now = Time.zone.now
    floor = [ Time.zone.from_week_id(now.week_id), now ].min
    [ now - ago, floor ].max.to_fs(:db)
  end
end
