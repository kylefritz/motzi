# Email log (ahoy_messages) retention: the last KEEP months stay in Postgres;
# older rows move to one Parquet file per calendar year in S3
# (s3://motzi/archive/ahoy_messages/2021.parquet, private). Parquet compresses
# this log ~30x (328k rows: 107 MB in Postgres, 3.3 MB as Parquet).
#
# Admin reads the archive on demand: the year files a page needs are
# downloaded to tmp/ once per version (keyed by ETag) and queried in-process
# with DuckDB. Nothing else reads archived rows: the send jobs only dedupe
# within the current menu, and the anomaly report and its eval only look at
# the last year.
#
# DuckDB is an optional gem (Gemfile group :email_archive). Where it isn't
# installed (a dev machine without libduckdb), available? is false and archiving and the admin panels
# switch off; rows simply stay in Postgres.
class EmailArchive
  KEEP = 12.months
  PREFIX = "archive/ahoy_messages".freeze

  # Archived columns: everything but the click-tracking token. Links in emails
  # this old no longer redirect through ahoy (they 404).
  COLUMNS = {
    "id" => "BIGINT", "user_id" => "BIGINT", "user_type" => "VARCHAR",
    "menu_id" => "BIGINT", "order_id" => "BIGINT", "pickup_day_id" => "BIGINT",
    "mailer" => "VARCHAR", "subject" => "VARCHAR", "to" => "VARCHAR",
    "sent_at" => "TIMESTAMP", "opened_at" => "TIMESTAMP", "clicked_at" => "TIMESTAMP",
    "job_id" => "VARCHAR", "job_name" => "VARCHAR"
  }.freeze
  TIME_COLUMNS = %w[sent_at opened_at clicked_at].freeze

  Row = Data.define(*COLUMNS.keys.map(&:to_sym)) do
    def archived? = true
  end

  class Error < StandardError; end

  def self.available?
    return @available unless @available.nil?

    @available = begin
      require "duckdb"
      true
    rescue LoadError
      false
    end
  end

  # Rows sent before this stay archived. Whole months, so a monthly run moves
  # exactly one month.
  def self.cutoff(now = Time.current)
    (now - KEEP).beginning_of_month
  end

  # For admin pages: the block's rows, or nil when loading failed (reported
  # to error tracking) so a missing file or S3 hiccup can't break the page.
  def self.load_for_admin(**context)
    yield new
  rescue StandardError => e
    Rails.error.report(e, handled: true, severity: :warning, context: context)
    nil
  end

  # S3 everywhere except the test environment, which sets
  # config.x.email_archive_store to a local folder so no test reaches S3.
  # An unset config.x key is an empty OrderedOptions, not nil, hence .presence
  # (error_events #4105, #4107, #4108).
  def self.default_store
    Rails.application.config.x.email_archive_store.presence || S3Store.new
  end

  def initialize(store: self.class.default_store, cache_dir: Rails.root.join("tmp/email_archive"))
    @store = store
    @cache_dir = Pathname.new(cache_dir)
  end

  attr_reader :store

  # Move rows sent before the cutoff into their year's Parquet file, then
  # delete them from Postgres. A row is deleted only after the uploaded file
  # is confirmed to hold it, so a failure part way leaves rows in Postgres
  # (and the next run picks them up; rows already in the file aren't added
  # twice). Returns { year => rows_moved }.
  def archive!(now: Time.current)
    raise Error, "DuckDB isn't installed (gem group :email_archive)" unless self.class.available?

    scope = Ahoy::Message.where(sent_at: ...self.class.cutoff(now))
    years = scope.distinct.pluck(Arel.sql("EXTRACT(YEAR FROM sent_at)::int")).sort
    years.to_h { |year| [ year, archive_year!(year, scope.where(sent_at: Time.utc(year)...Time.utc(year + 1))) ] }
  end

  def archived_years
    @archived_years ||= store.keys(PREFIX).filter_map { |key| key[%r{/(\d{4})\.parquet\z}, 1]&.to_i }.sort
  end

  # Archived emails for a user, newest first. Reads only the years since the
  # user signed up; [] without touching S3 for anyone newer than the cutoff.
  def for_user(user)
    return [] if user.created_at >= self.class.cutoff

    years = archived_years.select { |year| year >= user.created_at.year }
    query(years, "user_type = 'User' AND user_id = ?", user.id)
  end

  # Archived emails for a menu. A menu's emails go out within a few weeks of
  # it being created, so this reads that year (and the next, for late-December
  # menus).
  def for_menu(menu)
    return [] if menu.created_at >= self.class.cutoff

    years = archived_years & [ menu.created_at.year, menu.created_at.year + 1 ]
    query(years, "menu_id = ?", menu.id)
  end

  # Admin search. Each filter is optional; year narrows which files load.
  def search(to: nil, user_id: nil, menu_id: nil, subject: nil, year: nil, limit: 500)
    conditions = []
    binds = []
    if to.present?
      conditions << "\"to\" ILIKE ?"
      binds << "%#{to}%"
    end
    if subject.present?
      conditions << "subject ILIKE ?"
      binds << "%#{subject}%"
    end
    if user_id.present?
      conditions << "user_id = ?"
      binds << user_id.to_i
    end
    if menu_id.present?
      conditions << "menu_id = ?"
      binds << menu_id.to_i
    end
    years = year.present? ? archived_years & [ year.to_i ] : archived_years
    query(years, conditions.join(" AND ").presence || "TRUE", *binds, limit: limit)
  end

  private

  def archive_year!(year, scope)
    key = "#{PREFIX}/#{year}.parquet"
    Dir.mktmpdir("email_archive") do |dir|
      with_duckdb do |con|
        con.query("CREATE TABLE emails (#{COLUMNS.map { |c, type| "\"#{c}\" #{type}" }.join(', ')})")

        existing = File.join(dir, "existing.parquet")
        if store.exists?(key)
          store.download(key, existing)
          con.query("INSERT INTO emails SELECT #{column_list} FROM read_parquet(?)", existing)
        end
        in_file = con.query("SELECT id FROM emails").map(&:first).to_set
        before = in_file.size

        appender = con.appender("emails")
        scope.in_batches(of: 5_000) do |batch|
          batch.pluck(*COLUMNS.keys).each do |values|
            next if in_file.include?(values.first)

            appender.append_row(*values.map { |v| v.is_a?(Time) ? v.utc : v })
            in_file << values.first
          end
        end
        appender.flush
        appender.close

        added = in_file.size - before
        out = File.join(dir, "#{year}.parquet")
        con.query("COPY (SELECT * FROM emails ORDER BY sent_at, id) TO '#{out}' (FORMAT parquet, COMPRESSION zstd)")
        written = con.query("SELECT count(*) FROM read_parquet(?)", out).first.first
        raise Error, "#{key}: wrote #{written} rows, expected #{in_file.size}" unless written == in_file.size

        if added.positive?
          store.upload(key, out)
          raise Error, "#{key}: upload size mismatch" unless store.size(key) == File.size(out)
        end

        # Everything in Postgres for this year is now in the file (either just
        # added or there from an earlier run whose delete didn't finish).
        in_file.each_slice(5_000) { |ids| scope.where(id: ids).delete_all }
        added
      end
    end
  end

  def query(years, where, *binds, limit: nil)
    return [] unless self.class.available?

    files = years.filter_map { |year| local_copy(year) }
    return [] if files.empty?

    select = COLUMNS.keys.map { |c| TIME_COLUMNS.include?(c) ? "epoch_us(\"#{c}\") AS \"#{c}\"" : "\"#{c}\"" }.join(", ")
    sql = "SELECT #{select} FROM read_parquet([#{files.map { |f| "'#{f}'" }.join(', ')}]) " \
          "WHERE #{where} ORDER BY sent_at DESC, id DESC"
    sql += " LIMIT #{limit.to_i}" if limit

    with_duckdb do |con|
      con.query(sql, *binds).map do |values|
        attrs = COLUMNS.keys.zip(values).to_h
        TIME_COLUMNS.each { |c| attrs[c] = attrs[c] && Time.zone.at(attrs[c] / 1_000_000r) }
        Row.new(**attrs.transform_keys(&:to_sym))
      end
    end
  end

  # One local copy per year, named by ETag so a rewritten file is fetched
  # again and stale copies are removed.
  def local_copy(year)
    key = "#{PREFIX}/#{year}.parquet"
    etag = store.etag(key) or return nil

    FileUtils.mkdir_p(@cache_dir)
    path = @cache_dir.join("#{year}-#{etag.delete('"')}.parquet")
    unless path.exist?
      Dir.glob(@cache_dir.join("#{year}-*.parquet")).each { |stale| File.delete(stale) }
      store.download(key, path.to_s)
    end
    path.to_s
  end

  def column_list
    COLUMNS.keys.map { |c| "\"#{c}\"" }.join(", ")
  end

  # DuckDB stores TIMESTAMP as wall-clock time. Pin the session to UTC so
  # Postgres's UTC times go in and come out unshifted; reads use epoch_us.
  def with_duckdb
    db = DuckDB::Database.open
    con = db.connect
    con.query("SET TimeZone = 'UTC'")
    yield con
  ensure
    con&.close
    db&.close
  end
end
