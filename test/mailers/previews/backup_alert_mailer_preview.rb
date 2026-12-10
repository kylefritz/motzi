# Preview all emails at http://localhost:3000/rails/mailers/backup_alert_mailer
class BackupAlertMailerPreview < ApplicationMailerPreview
  def backup_failed
    return missing("Need the User.kyle account (the alert's recipient).") unless User.kyle

    BackupAlertMailer.backup_failed("DbBackup::Error", "pg_dump exited 1: connection refused")
  end
end
