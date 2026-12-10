require "test_helper"
require "minitest/mock"

class CaptureDbBackupJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  class FakeBackup
    def initialize(error: nil) = @error = error
    attr_reader :ran

    def run!
      @ran = true
      raise @error if @error

      DbBackup::Result.new(key: "backups/postgres/2026-12-10.dump", bytes: 42, pruned: [ "backups/postgres/2026-11-01.dump" ])
    end
  end

  def with_env(values)
    previous = values.keys.index_with { |key| ENV[key] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| ENV[key] = value }
  end

  test "runs the pg_dump backup without sending mail" do
    fake = FakeBackup.new

    DbBackup.stub(:new, fake) do
      assert_no_emails { CaptureDbBackupJob.perform_now }
    end
    assert fake.ran
  end

  # One path everywhere: Heroku's stack ships pg_dump 18 (same major as the
  # server), so the job no longer needs HEROKU_API_KEY or the backups API.
  test "uses pg_dump on Heroku too, with no Heroku API key" do
    fake = FakeBackup.new

    with_env("DYNO" => "worker.1", "HEROKU_API_KEY" => nil) do
      DbBackup.stub(:new, fake) { CaptureDbBackupJob.perform_now }
    end
    assert fake.ran
  end

  test "a failed backup is reported to error tracking, emails Kyle and re-raises" do
    error = DbBackup::Error.new("pg_dump exited 1: connection refused")

    DbBackup.stub(:new, FakeBackup.new(error: error)) do
      assert_emails 1 do
        assert_error_reported(DbBackup::Error) do
          raised = assert_raises(DbBackup::Error) { CaptureDbBackupJob.perform_now }
          assert_same error, raised
        end
      end
    end

    mail = ActionMailer::Base.deliveries.last
    assert_equal "Motzi: database backup failed", mail.subject
    assert_includes mail.body.to_s, "pg_dump exited 1: connection refused"
  end

  test "a broken alert email doesn't hide the backup error" do
    error = DbBackup::Error.new("boom")

    DbBackup.stub(:new, FakeBackup.new(error: error)) do
      BackupAlertMailer.stub(:backup_failed, ->(*) { raise Net::SMTPFatalError, "smtp down" }) do
        assert_raises(DbBackup::Error) { CaptureDbBackupJob.perform_now }
      end
    end
  end
end
