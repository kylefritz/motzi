require "open3"
require "aws-sdk-s3"

# Nightly logical backup of the app database, independent of the host (#487):
# `pg_dump -Fc` of DATABASE_URL into a temp file, uploaded to the private
# S3 bucket under backups/postgres/<YYYY-MM-DD>.dump (only s3://motzi/public/
# is publicly readable), checked by size, then old dumps are pruned.
#
# Restore: download a dump, then
#   pg_restore --clean --if-exists --no-owner --no-acl -d <DATABASE_URL> <file>.dump
#
# On Railway the Dockerfile installs postgresql-client-18 (matching the server).
#
# Production only: anywhere else run! refuses unless DB_BACKUP_ALLOW=1. A
# development box has the real AWS keys in .env, so a stray run would upload a
# dump of the local database as today's production backup and then prune real
# backups.
class DbBackup
  BUCKET = "motzi".freeze
  PREFIX = "backups/postgres".freeze
  KEY_PATTERN = %r{\A#{PREFIX}/(\d{4}-\d{2}-\d{2})\.dump\z}

  # Retention: the 14 newest daily dumps, plus the earliest dump of each of the
  # 12 newest months that have one (normally the 1st). Counting dumps rather
  # than calendar days means a stretch of failed runs never ages out the last
  # good copies.
  DAILY_KEEP = 14
  MONTHLY_KEEP = 12

  # Rows that are disposable and rebuilt on demand; their schema is still dumped.
  EXCLUDE_TABLE_DATA = %w[solid_cache_entries].freeze

  # pg_dump's custom format starts with this magic.
  DUMP_MAGIC = "PGDMP".b

  class Error < StandardError; end
  # Raised outside production unless DB_BACKUP_ALLOW=1.
  class NotAllowed < Error; end

  Result = Data.define(:key, :bytes, :pruned)

  # runner: Open3.capture3-compatible callable (tests swap it out).
  def initialize(client: nil, database_url: nil, runner: Open3.method(:capture3), today: Time.zone.today)
    @client = client
    @database_url = database_url
    @runner = runner
    @today = today
  end

  def self.allowed?
    Rails.env.production? || ENV["DB_BACKUP_ALLOW"] == "1"
  end

  def run!
    raise NotAllowed, "DbBackup only runs in production (set DB_BACKUP_ALLOW=1 to run it in #{Rails.env})" unless self.class.allowed?

    key = "#{PREFIX}/#{@today.iso8601}.dump"
    bytes = Dir.mktmpdir("db_backup") do |dir|
      path = File.join(dir, "backup.dump")
      dump!(path)
      upload!(key, path)
    end
    Result.new(key: key, bytes: bytes, pruned: prune!)
  end

  # Keys (among dated backup keys) the retention rule lets go. Pure, so it's
  # easy to test; anything not matching KEY_PATTERN is never touched.
  def self.expired_keys(keys)
    dated = keys.filter_map do |key|
      match = KEY_PATTERN.match(key)
      [ key, Date.iso8601(match[1]) ] if match
    end.sort_by(&:last)

    daily = dated.last(DAILY_KEEP).map(&:first)
    monthly = dated.group_by { |_key, date| date.beginning_of_month }
                   .sort_by(&:first).last(MONTHLY_KEEP)
                   .map { |_month, entries| entries.first.first }

    dated.map(&:first) - daily - monthly
  end

  private

  def dump!(path)
    command = [
      "pg_dump", "--format=custom", "--no-owner", "--no-acl",
      *EXCLUDE_TABLE_DATA.map { |table| "--exclude-table-data=#{table}" },
      "--file=#{path}", "--dbname=#{database_url}"
    ]
    _out, err, process = @runner.call(*command)
    raise Error, "pg_dump exited #{process.exitstatus}: #{redact(err).strip.truncate(500)}" unless process.success?

    size = File.exist?(path) ? File.size(path) : 0
    raise Error, "pg_dump wrote an empty file" if size.zero?
    raise Error, "pg_dump output is not a custom-format dump" unless File.binread(path, DUMP_MAGIC.bytesize) == DUMP_MAGIC
  rescue Errno::ENOENT => e
    raise Error, "pg_dump not found on PATH (#{e.message})"
  end

  def upload!(key, path)
    size = File.size(path)
    File.open(path, "rb") do |file|
      client.put_object(bucket: BUCKET, key: key, body: file, content_type: "application/octet-stream")
    end

    uploaded = client.head_object(bucket: BUCKET, key: key).content_length
    raise Error, "uploaded #{key} is #{uploaded} bytes, expected #{size}" unless uploaded == size

    size
  end

  def prune!
    keys = client.list_objects_v2(bucket: BUCKET, prefix: "#{PREFIX}/").flat_map { |page| page.contents.map(&:key) }
    self.class.expired_keys(keys).each { |key| client.delete_object(bucket: BUCKET, key: key) }
  end

  def database_url
    @database_url ||= ENV["DATABASE_URL"].presence || ActiveRecord::Base.connection_db_config.database
  end

  # Never let a password from the connection string reach logs or error_events.
  def redact(text)
    text.to_s.gsub(%r{(postgres(?:ql)?://[^:/@\s]*):[^@\s]*@}, '\1:[FILTERED]@')
  end

  def client
    @client ||= Aws::S3::Client.new(region: "us-east-1")
  end
end
