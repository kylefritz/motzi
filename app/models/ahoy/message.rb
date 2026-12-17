class Ahoy::Message < ApplicationRecord
  self.table_name = "ahoy_messages"

  belongs_to :user, polymorphic: true, optional: true
  belongs_to :menu, optional: true
  belongs_to :pickup_day, optional: true
  belongs_to :order, optional: true

  # Which service sent it (db/migrate/20261210140000). NULL: unknown (dev/test).
  # suppressed: nothing was sent, the address bounced or complained (HttpsMailDelivery).
  enum :provider, { sendgrid: 1, cloudflare: 2, resend: 3, suppressed: 4 }, prefix: :sent_via, validate: { allow_nil: true }
end
