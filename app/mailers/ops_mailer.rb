# Base for operator-facing mail (activity reports, backup alerts, feedback
# notifications). Sent from its own address so it can be routed separately
# from customer menu/reminder/confirmation mail (#405).
#
# Override with OPS_MAIL_FROM. Keep it on the SendGrid-authenticated sending
# domain (marketing_domain) so SPF/DKIM still align.
class OpsMailer < ApplicationMailer
  default from: -> { OpsMailer.from_address }

  def self.from_address
    ENV["OPS_MAIL_FROM"].presence ||
      "#{Setting.shop.short_name} Ops <ops@#{Setting.shop.marketing_domain}>"
  end

  # Where operator mail goes: Kyle's own address alone (never email_list: his
  # additional_email is Meg's). nil when there is no Kyle user, and then the
  # actions below return without calling mail, so nothing is sent.
  def self.kyle_email
    User.kyle&.email.presence
  end
end
