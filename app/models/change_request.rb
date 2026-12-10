# "Ask Kyle to change something" (#544): a note from an admin or a pizza chef,
# sent from the page they were on, with numbered pins on the things they
# tapped and a picture of what they drew. A coding agent picks up the open
# ones (bin/change-requests), makes the change and replies; the reply shows
# under the note on the page.
#
# Adapted from Kyle's feedback skill (github.com/kylefritz/feedback-skill),
# with the notes in Motzi's own database instead of a Worker + D1.
class ChangeRequest < ApplicationRecord
  STATUSES = %w[open done wontfix].freeze
  # The PR or issue that resolved a request, on this repo's GitHub
  GITHUB_REPO = "kylefritz/motzi".freeze
  RESOLVED_BY_FORMAT = %r{\Ahttps://github\.com/[\w.-]+/[\w.-]+/(pull|issues)/\d+\z}
  MAX_BODY = 4000
  MAX_PINS = 40
  MAX_PICTURE_BYTES = 1_500_000

  belongs_to :user
  has_one_attached :picture

  validates :page, presence: true, length: { maximum: 300 }
  validates :body, length: { maximum: MAX_BODY }
  validates :status, inclusion: { in: STATUSES }
  validates :resolved_by_url, format: { with: RESOLVED_BY_FORMAT, message: "has to be a GitHub pull request or issue link" },
                              allow_blank: true
  # text columns only hold valid UTF-8; a binary string from a script is cleaned, never stored raw
  before_validation :clean_text
  validate :says_something

  scope :pending, -> { where(status: "open") }
  scope :newest, -> { order(created_at: :desc) }

  # Admins see every request; a pizza chef sees only their own
  def self.visible_to(user)
    return none unless user&.pizza_kitchen_access?
    user.is_admin? ? all : where(user: user)
  end

  def self.sender?(user)
    user&.pizza_kitchen_access? || false
  end

  # Pins as the widget sent them, trimmed to what a pin can have
  def self.clean_pins(raw)
    Array(raw).first(MAX_PINS).each_with_index.map do |pin, i|
      pin = pin.respond_to?(:to_unsafe_h) ? pin.to_unsafe_h : pin.to_h
      pin = pin.stringify_keys
      { "n" => i + 1, "x" => number(pin["x"]), "y" => number(pin["y"]),
        "id" => MarketingCopy.utf8(pin["id"]).first(200).presence, "label" => MarketingCopy.utf8(pin["label"]).first(200).presence }
    end
  end

  def self.number(value)
    Float(value).round(1)
  rescue ArgumentError, TypeError
    nil
  end

  # Stores the widget's picture (a JPEG data URL). Anything else is ignored.
  def attach_picture(data_url)
    prefix = "data:image/jpeg;base64,"
    return unless data_url.is_a?(String) && data_url.start_with?(prefix)

    bytes = Base64.decode64(data_url.delete_prefix(prefix))
    return if bytes.empty? || bytes.bytesize > MAX_PICTURE_BYTES || !bytes.start_with?("\xFF\xD8".b)

    picture.attach(io: StringIO.new(bytes), filename: "change-request.jpg", content_type: "image/jpeg")
  end

  # Pins are cleaned as they're set, so a binary string never reaches the JSON column
  def pins=(raw)
    super(self.class.clean_pins(raw))
  end

  # "545", "#545" or a full link, as a PR or issue link on this repo
  def self.github_url(kind, value)
    value = value.to_s.strip
    return value if value.match?(RESOLVED_BY_FORMAT)
    number = value.delete_prefix("#")
    "https://github.com/#{GITHUB_REPO}/#{kind == :issue ? 'issues' : 'pull'}/#{number}" if number.match?(/\A\d+\z/)
  end

  # resolved_by is the PR or issue link. `require_link` is for coding agents
  # (bin/change-requests): they can't close a request as done without one.
  def reply!(text, status: "done", resolved_by: nil, require_link: false)
    link = resolved_by.presence || resolved_by_url
    if require_link && status == "done" && link.blank?
      errors.add(:resolved_by_url, "is needed to close a request as done: link the PR or issue (--pr N or --issue N)")
      raise ActiveRecord::RecordInvalid, self
    end
    update!(reply: text.to_s.strip, status: status, replied_at: Time.current, resolved_by_url: link)
  end

  # "PR #545" / "Issue #12", for the link under a reply
  def resolved_by_label
    return if resolved_by_url.blank?
    kind, number = resolved_by_url.match(%r{/(pull|issues)/(\d+)\z})&.captures
    "#{kind == 'pull' ? 'PR' : 'Issue'} ##{number}"
  end

  def open?
    status == "open"
  end

  private

  def clean_text
    %i[page link body view viewport reply resolved_by_url].each do |attr|
      value = self[attr]
      self[attr] = MarketingCopy.utf8(value) if value.is_a?(String)
    end
  end

  def says_something
    errors.add(:body, "is empty: write a note, tap something, or draw") if body.blank? && pins.blank? && strokes.to_i.zero?
  end
end
