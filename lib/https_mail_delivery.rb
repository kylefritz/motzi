require "net/http"
require "json"
require "openssl"

# Mail delivery method that sends over HTTPS APIs instead of SMTP.
#
# Railway blocks outbound SMTP below its Pro plan, so the SMTP setup we had on
# Heroku (FailoverSmtpDelivery) timed out on every message after the move.
# This sends through one of three HTTPS mail APIs: SendGrid's v3 Web API,
# Cloudflare Email Sending's send_raw API, and Resend's /emails API. The one
# named by MAIL_PRIMARY (sendgrid, cloudflare or resend; default sendgrid) goes
# first; if it's down or refuses the message, each configured backup is tried
# once, in BACKUP_ORDER (Resend, Cloudflare, SendGrid). A provider is in the
# chain only when its key is set (config/initializers/mail_failover.rb). All of
# them sign as motzibread.com, so DMARC passes whichever one sends.
#
# Cloudflare's send_raw takes the exact MIME message Rails built, headers and
# all. SendGrid's and Resend's APIs take JSON, so the message is translated:
# recipients, subject, text/html bodies, Reply-To, attachments and the extra
# headers we set (List-Unsubscribe, and Message-ID for the anomaly reports,
# which reply-ingress matches on).
#
# Every failover is reported to error tracking (warning, handled). If the last
# backup fails too, its error is raised to the caller: deliver_now raises, and a
# deliver_later job (ActionMailer::MailDeliveryJob) fails without retrying,
# since nothing sets retry_on for it. That's on purpose: a retry after a
# provider accepted the message but timed out would send it twice.
#
# A suppressed recipient is not an outage. Cloudflare refuses an address that
# bounced or marked us as spam (code 10205); sending it through Resend anyway
# would hurt that account's reputation (error_events #4192, #4193: a holiday
# reminder blast did exactly that). For a message to one address we stop
# there: nothing is sent, a warning is logged, its Ahoy message records the
# provider as "suppressed", and the member's weekly menu and reminder emails
# are turned off with a comment saying why (User.mail_suppressed!). Cloudflare doesn't say which address it
# refused, so a message to several still fails over, for the others' sake.
class HttpsMailDelivery
  class Error < StandardError; end
  class RecipientSuppressed < Error; end

  CLOUDFLARE_SUPPRESSED_CODE = 10205
  SUPPRESSED = "suppressed".freeze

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
  RESEND_URL = "https://api.resend.com/emails".freeze

  PROVIDERS = %i[sendgrid cloudflare resend].freeze
  # After the primary, the configured backups are tried in this order.
  BACKUP_ORDER = %i[resend cloudflare sendgrid].freeze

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
    primary = env["MAIL_PRIMARY"].to_s.strip.downcase.to_sym
    {
      primary: PROVIDERS.include?(primary) ? primary : :sendgrid,
      sendgrid_api_key: env["SENDGRID_PASSWORD"],
      cloudflare_api_token: env["CLOUDFLARE_EMAIL_TOKEN"],
      cloudflare_account_id: env["CLOUDFLARE_ACCOUNT_ID"],
      resend_api_key: env["RESEND_API_KEY"]
    }
  end

  # True when at least one provider is configured; any one alone works.
  # config/environments/production.rb turns deliveries on only then.
  def self.any_provider?(env = ENV)
    new(settings_from_env(env)).any_provider?
  end

  def any_provider?
    PROVIDERS.any? { |provider| configured?(provider) }
  end

  # The configured providers in the order they're tried: the primary, then the
  # backups in BACKUP_ORDER.
  def chain
    ([ settings[:primary] ] + BACKUP_ORDER).uniq.select { |provider| configured?(provider) }
  end

  def deliver!(mail)
    providers = chain
    raise Error, "no mail provider configured" if providers.empty?

    providers.each_with_index do |provider, i|
      return send_with(provider, mail)
    rescue *FAILOVER_ERRORS => e
      # to several addresses we can't tell which was refused, so it fails over
      return skip_suppressed(provider, mail, e) if e.is_a?(RecipientSuppressed) && single_recipient?(mail)

      backup = providers[i + 1]
      raise if backup.nil?

      Rails.error.report(e, handled: true, severity: :warning,
                            context: { mail_failover: "mail API failed, sending through the next one",
                                       primary: provider, backup: backup,
                                       message_id: mail.message_id, subject: mail.subject })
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

  # Resend /emails body for a Mail::Message. Addresses are "Name <email>"
  # strings; the same extra headers as SendGrid ride along in "headers".
  def self.resend_payload(mail)
    to = formatted(mail[:to])
    taken = to.map { |a| bare(a) }
    cc = formatted(mail[:cc]).reject { |a| taken.include?(bare(a)) }
    taken += cc.map { |a| bare(a) }
    bcc = formatted(mail[:bcc]).reject { |a| taken.include?(bare(a)) }

    payload = { from: formatted(mail[:from]).first, to: to, subject: mail.subject.to_s }
    payload[:cc] = cc if cc.any?
    payload[:bcc] = bcc if bcc.any?
    reply_to = formatted(mail[:reply_to])
    payload[:reply_to] = reply_to if reply_to.any?
    contents(mail).each { |c| payload[c[:type] == "text/html" ? :html : :text] ||= c[:value] }

    headers = extra_headers(mail)
    payload[:headers] = headers if headers.any?

    attachments = mail.attachments.map do |a|
      attachment = { content: [ a.decoded ].pack("m0"), filename: a.filename, content_type: a.mime_type }
      attachment[:content_id] = a.content_id.to_s.delete("<>") if a.inline? && a.content_id.present?
      attachment
    end
    payload[:attachments] = attachments if attachments.any?
    payload
  end

  def self.formatted(field)
    return [] if field.nil?

    field.field.addrs.map(&:format)
  end

  def self.bare(formatted_address)
    Mail::Address.new(formatted_address).address.downcase
  end
  private_class_method :formatted, :bare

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

  def single_recipient?(mail)
    Array(mail.smtp_envelope_to).map(&:downcase).uniq.one?
  end

  def skip_suppressed(provider, mail, error)
    Rails.logger.warn "[HttpsMailDelivery] skipped suppressed recipient provider=#{provider} " \
                      "to=#{Array(mail.smtp_envelope_to).first} subject=#{mail.subject.inspect} (#{error.message[0, 120]})"
    mail.delivery_provider = SUPPRESSED if mail.respond_to?(:delivery_provider=)
    turn_off_bulk_email(provider, mail)
  end

  # The member stops getting the weekly menu and reminders (User.mail_suppressed!).
  # Never lets a database problem fail the delivery.
  def turn_off_bulk_email(provider, mail)
    return unless defined?(User)

    User.mail_suppressed!(Array(mail.smtp_envelope_to).first, provider: provider.to_s.capitalize, subject: mail.subject)
  rescue StandardError => e
    Rails.error.report(e, handled: true, severity: :warning, context: { mail_suppressed: "couldn't turn off bulk email" })
  end

  def configured?(provider)
    case provider
    when :sendgrid then settings[:sendgrid_api_key].present?
    when :cloudflare then settings[:cloudflare_api_token].present? && settings[:cloudflare_account_id].present?
    when :resend then settings[:resend_api_key].present?
    end
  end

  # Records the provider that took the message on mail.delivery_provider, which
  # config/initializers/ahoy_email.rb saves as Ahoy::Message#provider.
  def send_with(provider, mail)
    case provider
    when :sendgrid then send_sendgrid(mail)
    when :cloudflare then send_cloudflare(mail)
    when :resend then send_resend(mail)
    end
    mail.delivery_provider = provider.to_s if mail.respond_to?(:delivery_provider=)
  end

  def send_resend(mail)
    post(RESEND_URL, self.class.resend_payload(mail), settings[:resend_api_key], "Resend")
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

    message = "#{name} returned #{response.code}: #{response.body.to_s[0, 500]}"
    raise RecipientSuppressed, message if name == "Cloudflare" && suppressed_response?(response)
    raise Error, message
  end

  def suppressed_response?(response)
    errors = JSON.parse(response.body.to_s)["errors"]
    Array(errors).any? { |e| e.is_a?(Hash) && e["code"] == CLOUDFLARE_SUPPRESSED_CODE }
  rescue JSON::ParserError, TypeError
    false
  end
end
