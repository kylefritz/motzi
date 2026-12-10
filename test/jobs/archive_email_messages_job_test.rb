require "test_helper"
require "minitest/mock"

class ArchiveEmailMessagesJobTest < ActiveJob::TestCase
  # Each test gets its own archive folder: tests run on parallel workers, and a
  # shared folder let one test's setup wipe another's archive mid-test.
  setup do
    Ahoy::Message.delete_all
    @dir = Dir.mktmpdir("archive_job_test")
    @previous_store = Rails.application.config.x.email_archive_store
    Rails.application.config.x.email_archive_store = EmailArchive::DirStore.new(File.join(@dir, "store"))
  end

  teardown do
    Rails.application.config.x.email_archive_store = @previous_store
    FileUtils.rm_rf(@dir)
  end

  test "moves emails older than the cutoff out of Postgres" do
    skip "DuckDB not installed" unless EmailArchive.available?

    user = users(:kyle)
    old = Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", sent_at: 2.years.ago)
    recent = Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", sent_at: 1.week.ago)

    ArchiveEmailMessagesJob.perform_now

    assert_equal [ recent.id ], Ahoy::Message.pluck(:id)
    archive = EmailArchive.new(cache_dir: File.join(@dir, "cache"))
    assert_equal [ old.id ], archive.search(user_id: user.id).map(&:id)
  end

  test "does nothing where DuckDB isn't installed" do
    Ahoy::Message.create!(user: users(:kyle), mailer: "MenuMailer#weekly_menu_email", sent_at: 2.years.ago)

    EmailArchive.stub(:available?, false) do
      ArchiveEmailMessagesJob.perform_now
    end

    assert_equal 1, Ahoy::Message.count
  end
end
