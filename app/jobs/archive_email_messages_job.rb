# Monthly: moves email log rows older than EmailArchive::KEEP to Parquet in S3.
# A no-op where DuckDB isn't installed (Heroku).
class ArchiveEmailMessagesJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "archive_email_messages"

  def perform
    unless EmailArchive.available?
      Rails.logger.info "[ArchiveEmailMessagesJob] DuckDB not installed; skipping"
      return
    end

    moved = EmailArchive.new.archive!
    Rails.logger.info "[ArchiveEmailMessagesJob] Archived #{moved.values.sum} emails sent before " \
                      "#{EmailArchive.cutoff.to_date} (#{moved.map { |y, n| "#{y}: #{n}" }.join(', ').presence || 'none'})"
  end
end
