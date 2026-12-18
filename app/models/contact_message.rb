class ContactMessage < ApplicationRecord
  # Clef's answer at or above this counts as a sales pitch. On the first 25
  # real messages, every pitch scored 0.98 or more and every customer 0.2 or less.
  SOLICITATION_THRESHOLD = 0.9

  validates :name, presence: true, length: { maximum: 255 }
  validates :email, presence: true, length: { maximum: 255 }
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :message, presence: true, length: { maximum: 5000 }
  validates :phone, length: { maximum: 30 }, allow_blank: true
  validate :phone_looks_real
  validates :user_agent, length: { maximum: 512 }, allow_blank: true

  scope :inbox, -> { where(spam: false) }
  scope :spam, -> { where(spam: true) }

  # A US number has 10 digits (11 with a leading 1), and neither the area code
  # nor the exchange starts with 0 or 1. A number written with a "+" and another
  # country code just needs a plausible length. Form-filling bots send things
  # like "541137111" or "1000000000"; a person who mistypes sees the error and
  # fixes it, so nothing real is lost.
  def self.plausible_phone?(phone)
    digits = phone.to_s.gsub(/\D/, "")
    return false if digits.match?(/(\d)\1{5}/) # 000000, 999999…
    return digits.length.between?(8, 15) if phone.to_s.strip.start_with?("+") && !digits.start_with?("1")

    digits = digits.delete_prefix("1") if digits.length == 11
    digits.match?(/\A[2-9]\d{2}[2-9]\d{6}\z/)
  end

  # A signed "the form was rendered now" stamp for the form's hidden field, and
  # its reader (nil when missing or tampered with).
  def self.form_started_token(now = Time.current)
    form_verifier.generate(now.to_i)
  end

  def self.form_started_at(token)
    seconds = form_verifier.verified(token.to_s)
    seconds && Time.zone.at(seconds.to_i)
  rescue ArgumentError
    nil
  end

  def self.form_verifier
    Rails.application.message_verifier(:contact_form)
  end
  private_class_method :form_verifier

  def mark_spam!(*reasons, score: spam_score)
    update!(spam: true, spam_reasons: (spam_reasons + reasons.map(&:to_s)).uniq, spam_score: score)
  end

  SPAM_REASON_LABELS = {
    "turnstile" => "Failed Cloudflare's bot check",
    "too_fast" => "Sent seconds after the page loaded",
    "solicitation" => "Sales pitch",
    "staff" => "Marked by staff"
  }.freeze

  # "Sales pitch (99%)", or the reasons joined, for the admin.
  def spam_label
    spam_reasons.map do |reason|
      label = SPAM_REASON_LABELS.fetch(reason, reason.humanize)
      reason == "solicitation" && spam_score ? "#{label} (#{(spam_score * 100).round}%)" : label
    end.join(", ").presence || "Spam"
  end

  # Emails the bakery once, however many times it's asked.
  def notify_bakery!
    return if notified_at.present?

    ContactMailer.notify_bakery(self).deliver_now
    update!(notified_at: Time.current)
  end

  private

  def phone_looks_real
    return if phone.blank? || errors.include?(:phone)

    errors.add(:phone, "doesn't look like a phone number") unless self.class.plausible_phone?(phone)
  end
end
