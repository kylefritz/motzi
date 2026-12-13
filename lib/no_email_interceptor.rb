# Customers the pizza kitchen comped without an email have a placeholder
# address on User::NO_EMAIL_DOMAIN. Every mailer runs through here: those
# addresses are dropped from to/cc/bcc, and a message left with nobody to go
# to isn't sent at all.
class NoEmailInterceptor
  FIELDS = %i[to cc bcc].freeze

  def self.delivering_email(message)
    dropped = false
    FIELDS.each do |field|
      addresses = Array(message.public_send(field))
      kept = addresses.reject { |address| User.no_email_address?(address) }
      next if kept.size == addresses.size

      dropped = true
      message.public_send(:"#{field}=", kept.presence)
    end
    return unless dropped

    if FIELDS.all? { |field| Array(message.public_send(field)).empty? }
      message.perform_deliveries = false
      Rails.logger.info "[NoEmailInterceptor] not sent: #{message.subject.inspect} was only for customers without an email"
    end
  end
end
