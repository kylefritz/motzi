require "net/smtp"
require "openssl"

# Mail delivery method that sends through a primary SMTP server and, if that
# server is down or refuses us, retries the same message once through a backup.
#
# Production: SendGrid is the primary; Cloudflare Email Sending's SMTP relay is
# the backup (config/initializers/mail_failover.rb). Both sign as
# motzibread.com, so DMARC passes whichever one sends.
#
# Every failover is reported to error tracking (warning, handled) so a SendGrid
# outage shows up in /admin/error_events even though members still get mail.
# If the backup fails too, its error is raised and the job retries as before.
class FailoverSmtpDelivery
  # Errors that mean "this provider didn't take the message". Net::SMTPError
  # covers every SMTP reply error (auth, 4xx busy/quota, 5xx refusals); the
  # rest are network failures reaching the server.
  FAILOVER_ERRORS = [
    Net::SMTPError,
    Net::OpenTimeout,
    Net::ReadTimeout,
    Errno::ECONNREFUSED,
    Errno::ECONNRESET,
    Errno::EHOSTUNREACH,
    Errno::ETIMEDOUT,
    SocketError,
    OpenSSL::SSL::SSLError,
    IOError
  ].freeze

  # Cloudflare Email Sending SMTP relay: implicit TLS on 465 only. The username
  # is the literal string "api_token"; the password is an API token with the
  # "Email Sending: Edit" permission.
  def self.cloudflare_settings(api_token, domain:)
    {
      address: "smtp.mx.cloudflare.net",
      port: 465,
      domain: domain,
      user_name: "api_token",
      password: api_token,
      authentication: :plain,
      tls: true,
      enable_starttls_auto: false
    }
  end

  attr_accessor :settings

  def initialize(settings)
    @settings = settings
  end

  def deliver!(mail)
    Mail::SMTP.new(settings.fetch(:primary)).deliver!(mail)
  rescue *FAILOVER_ERRORS => e
    backup = settings[:backup]
    raise if backup.blank?

    Rails.error.report(e, handled: true, severity: :warning,
                          context: { mail_failover: "primary SMTP failed, sending through backup",
                                     primary: settings[:primary][:address],
                                     backup: backup[:address],
                                     message_id: mail.message_id,
                                     subject: mail.subject })
    Mail::SMTP.new(backup).deliver!(mail)
  end
end
