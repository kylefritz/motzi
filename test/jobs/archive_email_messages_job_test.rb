require "test_helper"
require "minitest/mock"

class ArchiveEmailMessagesJobTest < ActiveJob::TestCase
  setup do
    Ahoy::Message.delete_all
    @store_root = Rails.root.join("tmp/email_archive_store#{ENV['TEST_ENV_NUMBER']}")
    FileUtils.rm_rf(@store_root)
  end

  teardown do
    FileUtils.rm_rf(@store_root)
  end

  test "moves emails older than the cutoff out of Postgres" do
    skip "DuckDB not installed" unless EmailArchive.available?

    user = users(:kyle)
    old = Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", sent_at: 2.years.ago)
    recent = Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", sent_at: 1.week.ago)

    ArchiveEmailMessagesJob.perform_now

    assert_equal [ recent.id ], Ahoy::Message.pluck(:id)
    assert_equal [ old.id ], EmailArchive.new.search(user_id: user.id).map(&:id)
  end

  test "does nothing where DuckDB isn't installed" do
    Ahoy::Message.create!(user: users(:kyle), mailer: "MenuMailer#weekly_menu_email", sent_at: 2.years.ago)

    EmailArchive.stub(:available?, false) do
      ArchiveEmailMessagesJob.perform_now
    end

    assert_equal 1, Ahoy::Message.count
  end
end
