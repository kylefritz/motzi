class BackupAlertMailer < OpsMailer
  def backup_failed(error_class, error_message)
    @error_class = error_class
    @error_message = error_message
    mail(to: User.kyle.email_list, subject: "Motzi: database backup failed") do |format|
      format.text
    end
  end
end
