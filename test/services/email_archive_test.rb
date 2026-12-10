require "test_helper"

class EmailArchiveTest < ActiveSupport::TestCase
  setup do
    # CI installs libduckdb, so the archive must be testable there.
    flunk "DuckDB missing in CI (install libduckdb before bundle install)" if ENV["CI"] && !EmailArchive.available?
    skip "DuckDB not installed (brew install duckdb, then bundle install)" unless EmailArchive.available?

    @dir = Dir.mktmpdir("email_archive_test")
    @store = EmailArchive::DirStore.new(File.join(@dir, "store"))
    @archive = EmailArchive.new(store: @store, cache_dir: File.join(@dir, "cache"))
    @now = Time.zone.parse("2026-12-15 10:00")
    @user = users(:kyle)
    @user.update_columns(created_at: Time.utc(2019, 1, 1))
    @menu = menus(:week1)
    @menu.update_columns(created_at: Time.utc(2024, 6, 1))
    Ahoy::Message.delete_all
  end

  teardown do
    FileUtils.rm_rf(@dir) if @dir
  end

  test "cutoff keeps the last 12 whole months" do
    assert_equal Time.zone.parse("2025-12-01"), EmailArchive.cutoff(@now)
  end

  test "moves old rows to one Parquet file per year and keeps recent ones" do
    old_2024 = send_email(Time.utc(2024, 6, 3, 14, 5, 6), opened_at: Time.utc(2024, 6, 3, 18, 0, 1), menu: @menu)
    old_2025 = send_email(Time.utc(2025, 3, 1, 12))
    recent = send_email(Time.utc(2026, 1, 5, 12))

    moved = @archive.archive!(now: @now)

    assert_equal({ 2024 => 1, 2025 => 1 }, moved)
    assert_equal [ recent.id ], Ahoy::Message.pluck(:id)
    assert_equal [ 2024, 2025 ], @archive.archived_years

    rows = @archive.for_user(@user)
    assert_equal [ old_2025.id, old_2024.id ], rows.map(&:id)

    row = rows.last
    assert row.archived?
    # Times come back exactly, not shifted by any time zone.
    assert_equal old_2024.sent_at, row.sent_at
    assert_equal Time.utc(2024, 6, 3, 18, 0, 1), row.opened_at
    assert_nil row.clicked_at
    assert_equal @user.email, row.to
    assert_equal "MenuMailer#weekly_menu_email", row.mailer
    assert_equal @menu.id, row.menu_id
  end

  test "a second run appends to the year's file without duplicating rows" do
    first = send_email(Time.utc(2024, 2, 1))
    @archive.archive!(now: @now)
    second = send_email(Time.utc(2024, 9, 1))

    assert_equal({ 2024 => 1 }, @archive.archive!(now: @now))
    assert_equal [ second.id, first.id ], @archive.for_user(@user).map(&:id)
  end

  test "rows already in the file but still in Postgres are deleted, not added twice" do
    email = send_email(Time.utc(2024, 2, 1))
    @archive.archive!(now: @now)
    # Simulate an earlier run that uploaded but died before deleting.
    Ahoy::Message.insert_all!([ email.attributes ])

    assert_equal({ 2024 => 0 }, @archive.archive!(now: @now))
    assert_equal 0, Ahoy::Message.count
    assert_equal [ email.id ], @archive.for_user(@user).map(&:id)
  end

  test "for_menu reads the menu's year" do
    send_email(Time.utc(2024, 6, 3), menu: @menu)
    send_email(Time.utc(2024, 6, 4))
    @archive.archive!(now: @now)

    assert_equal [ @menu.id ], @archive.for_menu(@menu).map(&:menu_id)
  end

  test "users and menus newer than the cutoff never touch the store" do
    @user.update_columns(created_at: 1.week.ago)
    store = Object.new # any call would raise NoMethodError
    archive = EmailArchive.new(store: store, cache_dir: File.join(@dir, "cache"))

    assert_equal [], archive.for_user(@user)
  end

  test "search filters by address and year" do
    send_email(Time.utc(2024, 6, 3))
    send_email(Time.utc(2025, 2, 3), to: "someone@else.com")
    @archive.archive!(now: @now)

    assert_equal [ "someone@else.com" ], @archive.search(to: "else").map(&:to)
    assert_equal 1, @archive.search(year: 2024).size
    assert_equal 2, @archive.search.size
  end

  test "a rewritten year file is downloaded again" do
    send_email(Time.utc(2024, 2, 1))
    @archive.archive!(now: @now)
    assert_equal 1, @archive.for_user(@user).size

    send_email(Time.utc(2024, 3, 1))
    @archive.archive!(now: @now)
    fresh = EmailArchive.new(store: @store, cache_dir: File.join(@dir, "cache"))
    assert_equal 2, fresh.for_user(@user).size
    assert_equal 1, Dir.glob(File.join(@dir, "cache", "2024-*.parquet")).size
  end

  private

  def send_email(sent_at, opened_at: nil, menu: nil, to: @user.email)
    Ahoy::Message.create!(user: @user, to: to, mailer: "MenuMailer#weekly_menu_email", subject: "This week's menu",
                          menu: menu, sent_at: sent_at, opened_at: opened_at, token: SecureRandom.hex(8))
  end
end
