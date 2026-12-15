# Transactional email in production goes out over HTTPS APIs (HttpsMailDelivery):
# SendGrid's v3 API first, Cloudflare Email Sending's send_raw API as the backup.
# Railway blocks outbound SMTP below its Pro plan, so SMTP isn't an option there.
#
# SENDGRID_PASSWORD is a SendGrid API key (SG.…; the SMTP user was "apikey").
# The backup needs CLOUDFLARE_EMAIL_TOKEN (an API token with Email Sending
# Write) and CLOUDFLARE_ACCOUNT_ID. Either provider alone works.
# MAIL_PRIMARY=cloudflare swaps the order.
if Rails.env.production?
  require "https_mail_delivery"

  ActiveSupport.on_load(:action_mailer) do
    add_delivery_method :https_api, HttpsMailDelivery, **HttpsMailDelivery.settings_from_env
    self.delivery_method = :https_api
  end
end
