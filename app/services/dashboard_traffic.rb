# Website traffic for the "Website traffic" panel on /admin/dashboard, built
# from the Ahoy visits and events the site already records.
#
# Which visits count (people, not scanners, bots, the uptime check or staff)
# is decided in app/sql_queries/_traffic_visits.sql.erb. Three aggregate
# queries in all (summary, daily, top lists), memoized, so the panel's query
# count doesn't grow with traffic.
class DashboardTraffic
  WINDOW_DAYS = 30
  NOW_MINUTES = 30
  TOP = 6
  MIN_COMPARE = 20 # fewer visitors than this before, and a % change means little

  # Top lists, in the order the panel shows them: dimension => title.
  TOP_LISTS = {
    "source" => "Where visits came from",
    "landing" => "Landing pages",
    "page" => "Pages viewed",
    "device" => "Devices",
    "browser" => "Browsers",
    "os" => "Operating systems"
  }.freeze

  attr_reader :now

  def initialize(now: Time.zone.now)
    @now = now
  end

  # Raw counts: now_visits, today_visits, today_visitors, yesterday_*, d7_*,
  # p7_*, d30_*, p30_* (visits and visitors), d30_ordered, p30_ordered.
  def summary
    @summary ||= begin
      row = SqlQuery.new(:dashboard_traffic_summary, **query_params(since: now - (2 * WINDOW_DAYS).days),
        today_start: now.in_time_zone.beginning_of_day, now_minutes: NOW_MINUTES).execute.first || {}
      row.transform_keys(&:to_sym).transform_values(&:to_i)
    end
  end

  # One row per day, oldest first: { label:, visits:, visitors: }
  def daily
    @daily ||= begin
      since = now.in_time_zone.to_date.beginning_of_day - (WINDOW_DAYS - 1).days
      SqlQuery.new(:dashboard_traffic_daily, **query_params(since: since), days: WINDOW_DAYS).execute.map do |r|
        day = r["day"].is_a?(Date) ? r["day"] : Date.parse(r["day"].to_s)
        { label: day.strftime("%-m/%-d"), visits: r["visits"].to_i, visitors: r["visitors"].to_i }
      end
    end
  end

  # Top labels for one TOP_LISTS dimension over the last WINDOW_DAYS:
  # [{ label:, count:, share: (0..1) }]
  def top(dimension)
    top_rows.fetch(dimension.to_s, [])
  end

  def any_visits?
    summary[:d30_visits].to_i.positive?
  end

  # The tiles above the chart. Same shape as DashboardInsights#tiles.
  def tiles
    s = summary
    [
      { key: "traffic-now", label: "Right now", value: s[:now_visits], tone: "muted",
        detail: "#{'visit'.pluralize(s[:now_visits])} in the last #{NOW_MINUTES} min" },
      period_tile("traffic-today", "Today", s[:today_visitors], s[:today_visits], s[:yesterday_visitors], "yesterday by this time"),
      period_tile("traffic-7d", "Last 7 days", s[:d7_visitors], s[:d7_visits], s[:p7_visitors], "the 7 days before"),
      period_tile("traffic-30d", "Last #{WINDOW_DAYS} days", s[:d30_visitors], s[:d30_visits], s[:p30_visitors], "the #{WINDOW_DAYS} days before"),
      conversion_tile
    ]
  end

  def chart_data
    daily
  end

  # "up 12% on the 7 days before", "down 3% on ...", "same as ...", or nil
  # when there is nothing to compare against. Below MIN_COMPARE a percentage
  # swings wildly (1 visit against 2 is "down 50%"), so it just gives the
  # earlier number.
  def self.change(current, previous, against)
    return nil if previous.to_i.zero?
    return "#{delimit(previous)} #{against}" if previous < MIN_COMPARE
    pct = ((current - previous) * 100.0 / previous).round
    return "same as #{against}" if pct.zero?
    "#{pct.positive? ? 'up' : 'down'} #{pct.abs}% on #{against}"
  end

  def self.delimit(number)
    ActiveSupport::NumberHelper.number_to_delimited(number)
  end

  private

  def query_params(since:)
    { since: since, as_of: now, exclude_user_ids: DashboardInsights::HOUSE_USER_IDS }
  end

  def top_rows
    @top_rows ||= SqlQuery.new(:dashboard_traffic_top, **query_params(since: now - WINDOW_DAYS.days), limit: TOP)
      .execute.group_by { |r| r["dimension"] }.transform_values do |rows|
        rows.map do |r|
          total = r["total"].to_i
          { label: r["label"], count: r["count"].to_i, share: total.positive? ? r["count"].to_f / total : 0.0 }
        end
      end
  end

  def period_tile(key, label, visitors, visits, previous_visitors, against)
    change = self.class.change(visitors, previous_visitors, against)
    { key: key, label: label, value: self.class.delimit(visitors), tone: change&.start_with?("up") ? "ok" : "muted",
      detail: "#{'visitor'.pluralize(visitors)}, #{self.class.delimit(visits)} #{'visit'.pluralize(visits)}", delta: change }
  end

  def conversion_tile
    s = summary
    rate = rate(s[:d30_ordered], s[:d30_visits])
    before = rate(s[:p30_ordered], s[:p30_visits])
    delta = ("#{format_rate(before)} the #{WINDOW_DAYS} days before" if before)
    { key: "traffic-ordered", label: "Visits that ordered", value: rate ? format_rate(rate) : "–", tone: "muted",
      detail: "#{self.class.delimit(s[:d30_ordered])} of #{self.class.delimit(s[:d30_visits])} #{'visit'.pluralize(s[:d30_visits])}, last #{WINDOW_DAYS} days",
      delta: delta }
  end

  def rate(part, whole)
    whole.to_i.positive? ? part.to_f / whole : nil
  end

  def format_rate(rate)
    pct = rate * 100
    "#{pct < 10 ? pct.round(1) : pct.round}%"
  end
end
