# Backup sender for transactional email. With CLOUDFLARE_EMAIL_TOKEN set in
# production, mail still goes out through SendGrid (smtp_settings in
# config/environments/production.rb), and any message SendGrid fails to take is
# retried through Cloudflare Email Sending (FailoverSmtpDelivery).
#
# MAIL_PRIMARY=cloudflare swaps the order: Cloudflare first, SendGrid as backup.
# Unset CLOUDFLARE_EMAIL_TOKEN to go back to plain SendGrid SMTP.
if Rails.env.production? && ENV["CLOUDFLARE_EMAIL_TOKEN"].present?
  require "failover_smtp_delivery"

  ActiveSupport.on_load(:action_mailer) do
    sendgrid = smtp_settings
    cloudflare = FailoverSmtpDelivery.cloudflare_settings(
      ENV["CLOUDFLARE_EMAIL_TOKEN"], domain: ShopConfig.shop.marketing_domain
    )
    primary, backup = ENV["MAIL_PRIMARY"] == "cloudflare" ? [ cloudflare, sendgrid ] : [ sendgrid, cloudflare ]

    add_delivery_method :failover_smtp, FailoverSmtpDelivery, primary: primary, backup: backup
    self.delivery_method = :failover_smtp
  end
end
