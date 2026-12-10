class CaptureDbBackupJob < ApplicationJob
  queue_as :default

  # Nightly pg_dump of the database to S3 (DbBackup). Works the same on Heroku
  # and Railway, so it no longer needs HEROKU_API_KEY.
  #
  # A failure goes to error tracking and emails Kyle, then re-raises so the job
  # shows as failed in Solid Queue (the error reporter skips the second report).
  def perform
    result = DbBackup.new.run!
    Rails.logger.info(
      "[CaptureDbBackupJob] Uploaded #{result.key} (#{result.bytes} bytes); pruned #{result.pruned.size}: #{result.pruned.join(', ')}"
    )
  rescue StandardError => e
    Rails.error.report(e, handled: false, severity: :error, context: { job: self.class.name })
    notify_failure(e)
    raise
  end

  private

  def notify_failure(error)
    BackupAlertMailer.backup_failed(error.class.name, error.message).deliver_now
  rescue StandardError => mail_error
    Rails.logger.error("[CaptureDbBackupJob] Could not send backup alert: #{mail_error.class}: #{mail_error.message}")
  end
end
