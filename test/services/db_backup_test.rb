require "test_helper"
require "minitest/mock"
require "aws-sdk-s3"

class DbBackupTest < ActiveSupport::TestCase
  DUMP_BYTES = "PGDMP#{'x' * 2048}".b
  DB_URL = "postgres://motzi:s3cret-pass@db.example.com:5432/motzi".freeze
  TODAY = Date.new(2026, 12, 10)

  # Stands in for Open3.capture3: records the command and writes the --file.
  class FakePgDump
    attr_reader :commands

    def initialize(bytes: DUMP_BYTES, exit_status: 0, stderr: "")
      @bytes = bytes
      @exit_status = exit_status
      @stderr = stderr
      @commands = []
    end

    def call(*command)
      @commands << command
      path = command.find { |arg| arg.start_with?("--file=") }.delete_prefix("--file=")
      File.binwrite(path, @bytes) if @bytes
      [ "", @stderr, Struct.new(:exitstatus) { def success? = exitstatus.zero? }.new(@exit_status) ]
    end
  end

  # run! refuses outside production unless DB_BACKUP_ALLOW=1.
  setup do
    @previous_allow = ENV["DB_BACKUP_ALLOW"]
    ENV["DB_BACKUP_ALLOW"] = "1"
  end

  teardown do
    ENV["DB_BACKUP_ALLOW"] = @previous_allow
  end

  test "refuses to run outside production without DB_BACKUP_ALLOW=1" do
    ENV.delete("DB_BACKUP_ALLOW")
    client = s3_client(existing_keys: [ "backups/postgres/2026-11-01.dump" ])
    runner = FakePgDump.new

    error = assert_raises(DbBackup::NotAllowed) { backup(client: client, runner: runner).run! }

    assert_match(/only runs in production/, error.message)
    assert_empty runner.commands, "pg_dump must not run"
    assert_empty client.api_requests, "nothing may be uploaded or pruned"
  end

  test "DB_BACKUP_ALLOW must be exactly 1" do
    ENV["DB_BACKUP_ALLOW"] = "true"
    assert_not DbBackup.allowed?
    ENV["DB_BACKUP_ALLOW"] = "1"
    assert DbBackup.allowed?
  end

  test "always allowed in production" do
    ENV.delete("DB_BACKUP_ALLOW")
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
      assert DbBackup.allowed?
    end
  end

  def s3_client(existing_keys: [], uploaded_size: DUMP_BYTES.bytesize)
    Aws::S3::Client.new(stub_responses: true).tap do |client|
      client.stub_responses(:list_objects_v2, contents: existing_keys.map { |key| { key: key } })
      client.stub_responses(:head_object, content_length: uploaded_size)
    end
  end

  def backup(client:, runner: FakePgDump.new)
    DbBackup.new(client: client, runner: runner, database_url: DB_URL, today: TODAY)
  end

  def requests(client, operation)
    client.api_requests.select { |request| request[:operation_name] == operation }
  end

  test "dumps with pg_dump -Fc, uploads to the private backups prefix and checks the size" do
    client = s3_client
    runner = FakePgDump.new

    result = backup(client: client, runner: runner).run!

    command = runner.commands.sole
    assert_equal "pg_dump", command.first
    assert_includes command, "--format=custom"
    assert_includes command, "--dbname=#{DB_URL}"
    assert_includes command, "--exclude-table-data=solid_cache_entries"

    put = requests(client, :put_object).sole
    assert_equal "motzi", put[:params][:bucket]
    assert_equal "backups/postgres/2026-12-10.dump", put[:params][:key]
    refute put[:params][:key].start_with?("public/")
    assert_equal "backups/postgres/2026-12-10.dump", requests(client, :head_object).sole[:params][:key]

    assert_equal "backups/postgres/2026-12-10.dump", result.key
    assert_equal DUMP_BYTES.bytesize, result.bytes
    assert_empty result.pruned
  end

  test "a failed pg_dump raises with its stderr, password redacted, and uploads nothing" do
    client = s3_client
    runner = FakePgDump.new(bytes: nil, exit_status: 1,
                            stderr: "pg_dump: error: connection to #{DB_URL} failed: timeout")

    error = assert_raises(DbBackup::Error) { backup(client: client, runner: runner).run! }

    assert_match(/pg_dump exited 1/, error.message)
    assert_match(/timeout/, error.message)
    refute_includes error.message, "s3cret-pass"
    assert_empty requests(client, :put_object)
    assert_empty requests(client, :delete_object)
  end

  test "pg_dump missing from PATH is a backup error" do
    runner = ->(*) { raise Errno::ENOENT, "pg_dump" }

    error = assert_raises(DbBackup::Error) { backup(client: s3_client, runner: runner).run! }
    assert_match(/pg_dump not found/, error.message)
  end

  test "output that isn't a custom-format dump is rejected before upload" do
    client = s3_client

    error = assert_raises(DbBackup::Error) { backup(client: client, runner: FakePgDump.new(bytes: "-- plain SQL")).run! }
    assert_match(/not a custom-format dump/, error.message)
    assert_empty requests(client, :put_object)
  end

  test "a size mismatch after upload fails and prunes nothing" do
    old = (1..20).map { |day| "backups/postgres/2026-11-%02d.dump" % day }
    client = s3_client(existing_keys: old, uploaded_size: 10)

    error = assert_raises(DbBackup::Error) { backup(client: client).run! }
    assert_match(/expected #{DUMP_BYTES.bytesize}/, error.message)
    assert_empty requests(client, :delete_object)
  end

  test "prunes dumps the retention rule lets go after a good upload" do
    keys = (1..30).map { |day| "backups/postgres/2026-11-%02d.dump" % day } + [ "backups/postgres/2026-12-10.dump" ]
    client = s3_client(existing_keys: keys)

    result = backup(client: client).run!

    deleted = requests(client, :delete_object).map { |request| request[:params][:key] }
    assert_equal result.pruned, deleted
    # Newest 14 are Nov 18–30 plus Dec 10; Nov 1 stays as November's monthly copy.
    assert_equal (2..17).map { |day| "backups/postgres/2026-11-%02d.dump" % day }, deleted.sort
  end

  test "retention keeps the 14 newest dumps and the earliest dump of each of the 12 newest months" do
    days = (Date.new(2025, 6, 1)..TODAY).to_a
    keys = days.map { |date| "backups/postgres/#{date.iso8601}.dump" }
    keys += [ "backups/postgres/notes.txt", "backups/postgres/2026-12-10.dump.partial" ]

    kept = keys - DbBackup.expired_keys(keys)

    daily = days.last(14).map { |date| "backups/postgres/#{date.iso8601}.dump" }
    monthly = (0..11).map { |back| "backups/postgres/#{(TODAY.beginning_of_month << back).iso8601}.dump" }
    assert_equal (daily | monthly | [ "backups/postgres/notes.txt", "backups/postgres/2026-12-10.dump.partial" ]).sort, kept.sort
    refute_includes kept, "backups/postgres/2025-12-01.dump" # 13th month back
    assert_includes kept, "backups/postgres/2026-01-01.dump"
  end

  test "retention keeps a month's earliest dump when the 1st is missing" do
    keys = %w[2026-10-03 2026-10-20 2026-11-02 2026-11-30].map { |date| "backups/postgres/#{date}.dump" }
    keys += (1..14).map { |day| "backups/postgres/2026-12-%02d.dump" % day }

    expired = DbBackup.expired_keys(keys)

    assert_equal %w[backups/postgres/2026-10-20.dump backups/postgres/2026-11-30.dump], expired.sort
  end

  test "retention never expires anything while there are 14 or fewer dumps" do
    keys = (1..14).map { |day| "backups/postgres/2026-12-%02d.dump" % day }
    assert_empty DbBackup.expired_keys(keys)
  end
end
