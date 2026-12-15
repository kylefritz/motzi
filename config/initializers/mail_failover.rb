# Transactional email in production goes out over HTTPS APIs (HttpsMailDelivery).
# Railway blocks outbound SMTP below its Pro plan, so SMTP isn't an option there.
#
# Providers, each on only when its key is set (any one alone works):
# - SendGrid: SENDGRID_PASSWORD, a SendGrid API key (SG.…; the SMTP user was "apikey").
# - Cloudflare Email Sending: CLOUDFLARE_EMAIL_TOKEN (an API token with Email
#   Sending Write) and CLOUDFLARE_ACCOUNT_ID.
# - Resend: RESEND_API_KEY (re_…), for a Resend account with motzibread.com verified.
# MAIL_PRIMARY (sendgrid, cloudflare or resend; default sendgrid) goes first;
# the rest are backups, tried in HttpsMailDelivery::BACKUP_ORDER.
if Rails.env.production?
  require "https_mail_delivery"

  ActiveSupport.on_load(:action_mailer) do
    add_delivery_method :https_api, HttpsMailDelivery, **HttpsMailDelivery.settings_from_env
    self.delivery_method = :https_api
  end
end
