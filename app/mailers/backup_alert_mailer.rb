class BackupAlertMailer < OpsMailer
  def backup_failed(error_class, error_message)
    @error_class = error_class
    @error_message = error_message
    return unless (to = OpsMailer.kyle_email)

    mail(to: to, subject: "Motzi: database backup failed") do |format|
      format.text
    end
  end
end
