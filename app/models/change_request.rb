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
  MAX_BODY = 4000
  MAX_PINS = 40
  MAX_PICTURE_BYTES = 1_500_000

  belongs_to :user
  has_one_attached :picture

  validates :page, presence: true, length: { maximum: 300 }
  validates :body, length: { maximum: MAX_BODY }
  validates :status, inclusion: { in: STATUSES }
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
        "id" => pin["id"].to_s.first(200).presence, "label" => pin["label"].to_s.first(200).presence }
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

  def reply!(text, status: "done")
    update!(reply: text.to_s.strip, status: status, replied_at: Time.current)
  end

  def open?
    status == "open"
  end

  private

  def says_something
    errors.add(:body, "is empty: write a note, tap something, or draw") if body.blank? && pins.blank? && strokes.to_i.zero?
  end
end
