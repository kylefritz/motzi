# The admin user picker's search (/admin/users/search.json): members whose
# name, email or additional email match every word typed, best match first,
# each with enough order and credit context to tell two Megs apart.
# The SQL is app/sql_queries/admin_user_search.sql.erb.
class UserSearch
  LIMIT = 10
  MAX_WORDS = 5

  def self.call(query: nil, ids: nil, limit: LIMIT)
    new(query: query, ids: ids, limit: limit).results
  end

  def initialize(query: nil, ids: nil, limit: LIMIT)
    @query = query.to_s.strip.downcase
    @ids = Array(ids).map(&:to_i).select(&:positive?).presence
    @limit = limit.to_i.clamp(1, 50)
  end

  def results
    return [] if @ids.nil? && words.empty?

    rows = SqlQuery.new(
      :admin_user_search,
      patterns: (words.map { |w| "%#{ActiveRecord::Base.sanitize_sql_like(w)}%" } unless @ids),
      user_ids: @ids,
      exact_email: @query,
      limit: @limit
    ).execute
    rows.map { |row| serialize(row) }
  end

  private

  def words
    @words ||= @query.split(/\s+/).reject(&:empty?).first(MAX_WORDS)
  end

  def serialize(row)
    name = [ row["first_name"], row["last_name"] ].compact.join(" ").presence
    {
      id: row["id"],
      name: name || row["email"],
      email: row["email"],
      additional_email: row["additional_email"].presence,
      credit_balance: row["credit_balance"].to_i,
      receive_weekly_menu: ActiveModel::Type::Boolean.new.cast(row["receive_weekly_menu"]) || false,
      last_order_at: utc_time(row["last_order_at"])&.in_time_zone&.iso8601,
      last_menu_name: row["last_menu_name"],
      recent_orders: row["recent_orders"].to_i
    }
  end

  # Raw rows hold timestamps as strings in UTC (timestamp without time zone).
  def utc_time(value)
    return value if value.nil? || value.respond_to?(:in_time_zone) && !value.is_a?(String)

    ActiveSupport::TimeZone["UTC"].parse(value)
  end
end
