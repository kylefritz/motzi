# The admin user picker's search (/admin/users/search.json): members whose
# name, email or additional email match every word typed, best match first,
# each with enough order and credit context to tell two Megs apart.
# The SQL is app/sql_queries/admin_user_search.sql.erb.
class UserSearch
  LIMIT = 10
  MAX_WORDS = 5
  TEXT_MATCH = "users.first_name ILIKE :pattern OR users.last_name ILIKE :pattern " \
               "OR users.email ILIKE :pattern OR users.additional_email ILIKE :pattern".freeze
  PHONE_MATCH = "regexp_replace(COALESCE(users.phone, ''), '\\D', '', 'g') LIKE :digits".freeze

  def self.call(query: nil, ids: nil, limit: LIMIT)
    new(query: query, ids: ids, limit: limit).results
  end

  # The /admin/users quick search (?search=): the same every-word-must-match
  # rule as a User relation, so the index can sort, scope and paginate it. A
  # word with 3 or more digits also matches phone numbers ("410 555 0101",
  # "(410) 555-0101" and "5550101" all find the same member).
  def self.relation(query, scope: User.all)
    words = query.to_s.strip.downcase.split(/\s+/).reject(&:empty?).first(MAX_WORDS)
    return scope.none if words.empty?

    words.reduce(scope) do |rel, word|
      digits = word.gsub(/\D/, "")
      rel.where(digits.size >= 3 ? "#{TEXT_MATCH} OR #{PHONE_MATCH}" : TEXT_MATCH,
                pattern: "%#{ActiveRecord::Base.sanitize_sql_like(word)}%", digits: "%#{digits}%")
    end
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
