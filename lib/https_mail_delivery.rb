require "net/http"
require "json"
require "openssl"

# Mail delivery method that sends over HTTPS APIs instead of SMTP.
#
# Railway blocks outbound SMTP below its Pro plan, so the SMTP setup we had on
# Heroku (FailoverSmtpDelivery) timed out on every message after the move.
# This sends through SendGrid's v3 Web API and, if SendGrid is down or refuses
# the message, retries it once through Cloudflare Email Sending's send_raw API.
# Both sign as motzibread.com, so DMARC passes whichever one sends.
#
# MAIL_PRIMARY=cloudflare swaps the order (config/initializers/mail_failover.rb).
#
# Cloudflare's send_raw takes the exact MIME message Rails built, headers and
# all. SendGrid's API takes JSON, so the message is translated: recipients,
# subject, text/html bodies, Reply-To, attachments and the extra headers we set
# (List-Unsubscribe, and Message-ID for the anomaly reports, which reply-ingress
# matches on).
#
# Every failover is reported to error tracking (warning, handled). If the backup
# fails too, its error is raised to the caller: deliver_now raises, and a
# deliver_later job (ActionMailer::MailDeliveryJob) fails without retrying,
# since nothing sets retry_on for it. That's on purpose: a retry after a
# provider accepted the message but timed out would send it twice.
class HttpsMailDelivery
  class Error < StandardError; end

  NETWORK_ERRORS = [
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
  FAILOVER_ERRORS = [ Error, *NETWORK_ERRORS ].freeze

  SENDGRID_URL = "https://api.sendgrid.com/v3/mail/send".freeze
  CLOUDFLARE_URL = "https://api.cloudflare.com/client/v4/accounts/%s/email/sending/send_raw".freeze

  # Headers SendGrid sets itself or takes from dedicated fields; everything else
  # we put on a message is passed through in "headers".
  SENDGRID_OWN_HEADERS = %w[
    from to cc bcc subject reply-to content-type content-transfer-encoding
    mime-version date return-path dkim-signature received
  ].freeze

  attr_accessor :settings

  def initialize(settings)
    @settings = settings
  end

  # Settings from the environment (config/initializers/mail_failover.rb).
  def self.settings_from_env(env = ENV)
    {
      primary: env["MAIL_PRIMARY"] == "cloudflare" ? :cloudflare : :sendgrid,
      sendgrid_api_key: env["SENDGRID_PASSWORD"],
      cloudflare_api_token: env["CLOUDFLARE_EMAIL_TOKEN"],
      cloudflare_account_id: env["CLOUDFLARE_ACCOUNT_ID"]
    }
  end

  # True when at least one provider is configured; either alone works.
  # config/environments/production.rb turns deliveries on only then.
  def self.any_provider?(env = ENV)
    new(settings_from_env(env)).any_provider?
  end

  def any_provider?
    configured?(:sendgrid) || configured?(:cloudflare)
  end

  def deliver!(mail)
    order = settings[:primary] == :cloudflare ? %i[cloudflare sendgrid] : %i[sendgrid cloudflare]
    primary, backup = order.select { |provider| configured?(provider) }
    raise Error, "no mail provider configured" if primary.nil?

    begin
      send_with(primary, mail)
    rescue *FAILOVER_ERRORS => e
      raise if backup.nil?

      Rails.error.report(e, handled: true, severity: :warning,
                            context: { mail_failover: "primary mail API failed, sending through backup",
                                       primary: primary, backup: backup,
                                       message_id: mail.message_id, subject: mail.subject })
      send_with(backup, mail)
    end
  end

  # SendGrid v3 /mail/send body for a Mail::Message.
  def self.sendgrid_payload(mail)
    to = addresses(mail[:to])
    taken = to.map { |a| a[:email].downcase }
    cc = addresses(mail[:cc]).reject { |a| taken.include?(a[:email].downcase) }
    taken += cc.map { |a| a[:email].downcase }
    bcc = addresses(mail[:bcc]).reject { |a| taken.include?(a[:email].downcase) }

    personalization = { to: to }
    personalization[:cc] = cc if cc.any?
    personalization[:bcc] = bcc if bcc.any?

    payload = {
      personalizations: [ personalization ],
      from: addresses(mail[:from]).first,
      subject: mail.subject.to_s,
      content: contents(mail)
    }
    reply_to = addresses(mail[:reply_to]).first
    payload[:reply_to] = reply_to if reply_to

    headers = extra_headers(mail)
    payload[:headers] = headers if headers.any?

    attachments = mail.attachments.map do |a|
      { content: [ a.decoded ].pack("m0"), filename: a.filename, type: a.mime_type,
        disposition: a.inline? ? "inline" : "attachment" }
    end
    payload[:attachments] = attachments if attachments.any?
    payload
  end

  def self.addresses(field)
    return [] if field.nil?

    field.field.addrs.map do |a|
      a.display_name.present? ? { email: a.address, name: a.display_name } : { email: a.address }
    end
  end

  # text/plain must come before text/html for SendGrid.
  def self.contents(mail)
    parts = []
    text = mail.multipart? ? mail.text_part : (mail.mime_type == "text/plain" ? mail : nil)
    html = mail.multipart? ? mail.html_part : (mail.mime_type == "text/html" ? mail : nil)
    parts << { type: "text/plain", value: text.decoded } if text
    parts << { type: "text/html", value: html.decoded } if html
    parts << { type: "text/plain", value: mail.body.decoded } if parts.empty?
    parts
  end

  def self.extra_headers(mail)
    headers = {}
    headers["Message-ID"] = "<#{mail.message_id}>" if mail.message_id.present?
    mail.header.fields.each do |field|
      name = field.name.to_s
      next if SENDGRID_OWN_HEADERS.include?(name.downcase) || name.casecmp?("message-id")

      headers[name] = field.value.to_s
    end
    headers
  end

  private

  def configured?(provider)
    case provider
    when :sendgrid then settings[:sendgrid_api_key].present?
    when :cloudflare then settings[:cloudflare_api_token].present? && settings[:cloudflare_account_id].present?
    end
  end

  # Records the provider that took the message on mail.delivery_provider, which
  # config/initializers/ahoy_email.rb saves as Ahoy::Message#provider.
  def send_with(provider, mail)
    provider == :sendgrid ? send_sendgrid(mail) : send_cloudflare(mail)
    mail.delivery_provider = provider.to_s if mail.respond_to?(:delivery_provider=)
  end

  def send_sendgrid(mail)
    post(SENDGRID_URL, self.class.sendgrid_payload(mail), settings[:sendgrid_api_key], "SendGrid")
  end

  def send_cloudflare(mail)
    body = {
      from: mail.smtp_envelope_from,
      recipients: mail.smtp_envelope_to.uniq(&:downcase),
      mime_message: mail.encoded
    }
    post(format(CLOUDFLARE_URL, settings[:cloudflare_account_id]), body, settings[:cloudflare_api_token], "Cloudflare")
  end

  def post(url, body, token, name)
    uri = URI(url)
    request = Net::HTTP::Post.new(uri)
    request["Authorization"] = "Bearer #{token}"
    request["Content-Type"] = "application/json"
    request.body = JSON.generate(body)

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
      http.request(request)
    end
    return response if response.is_a?(Net::HTTPSuccess)

    raise Error, "#{name} returned #{response.code}: #{response.body.to_s[0, 500]}"
  end
end
