class User < ApplicationRecord
  include Hashid::Rails
  default_scope { order("LOWER(first_name), LOWER(last_name)") }
  devise :database_authenticatable, :registerable, :recoverable, :rememberable, :validatable, :trackable
  has_many :credit_items, dependent: :destroy
  has_many :messages, class_name: "Ahoy::Message", as: :user
  has_many :orders, dependent: :destroy
  # pizza orders this user put on the house (kitchen comps)
  has_many :comped_orders, class_name: "Order", foreign_key: :comped_by_id, inverse_of: :comped_by,
                           dependent: :nullify
  has_many :order_items, through: :orders
  has_many :visits, class_name: "Ahoy::Visit"
  # Toggling marketing preview is UI state, not a content change worth a version.
  has_paper_trail ignore: VersionPolicy::USER_IGNORE, skip: VersionPolicy::USER_SKIP
  # Users who receive the weekly menu email
  scope :receive_weekly_menu, -> { not_owners.where(receive_weekly_menu: true) }

  # Users who should receive the "haven't ordered" reminder.
  # Gated by receive_weekly_menu because the reminder only makes sense
  # if the user received the menu email in the first place.
  scope :receive_havent_ordered_reminder, -> {
    not_owners.where(receive_weekly_menu: true, receive_havent_ordered_reminder: true)
  }

  # Users who should receive the day-of pickup reminder
  scope :receive_day_of_reminder, -> { not_owners.where(receive_day_of_reminder: true) }
  scope :mailing_list, -> { where(mailing_list: true) }
  scope :owners, -> { where(email: [ MAYA_EMAIL, RUSSELL_EMAIL ]) }
  scope :not_owners, -> { where.not(email: [ MAYA_EMAIL, RUSSELL_EMAIL ]) }
  scope :admin, -> { where(is_admin: true) }
  scope :spam, -> { where(id: SqlQuery.new(:spam_user_ids).execute.pluck("id")) }
  before_validation(on: :create) do
    # if no password, set random passwords on user
    self.password = SecureRandom.base64(16) if self.password.blank?
  end
  before_validation do
    # nil becomes "", which the email validation then rejects
    self.email = email.to_s.strip.downcase
  end
  # Sticky per-admin "preview the new marketing site" mode. The flag only
  # counts for admins; a non-admin with it set sees nothing different.
  def previewing_marketing?
    is_admin? && preview_marketing?
  end

  before_save :clear_dependent_email_preferences
  def clear_dependent_email_preferences
    self.receive_havent_ordered_reminder = false unless receive_weekly_menu
  end

  def credits
    # an unsaved user has bought and spent nothing
    return 0 if new_record?

    SqlQuery.new(:user_credits, user_ids: [ self.id ]).execute.first["credit_balance"]
  end

  # by: the user whose request created the entry (PaperTrail's whodunnit), so
  # an admin's adjustment reads differently from the member's own purchase.
  # nil when nobody was signed in (Stripe's webhook, a console script, or rows
  # older than the version history).
  CreditLedgerEntry = Struct.new(:at, :change, :balance, :source, :by, keyword_init: true)

  # Every credit purchase and every credit-paid order, oldest first, with the
  # balance after each one. Mirrors the arithmetic in
  # app/sql_queries/_user_credits.sql.erb so the last balance equals #credits.
  def credit_ledger
    # quantity is nullable on old rows; SUM skips NULLs, so count them as 0
    purchases = credit_items.map { |ci| { at: ci.created_at, change: ci.quantity.to_i, source: ci } }
    deductions = orders.spent_credits.includes(:menu, order_items: [ :item, :pickup_day ])
                       .map { |o| { at: o.created_at, change: -o.credits_used, source: o } }
    entries = purchases + deductions
    creators = record_creators(entries.map { |e| e[:source] })

    balance = 0
    entries.sort_by { |e| [ e[:at], e[:source].class.name, e[:source].id ] }.map do |e|
      balance += e[:change]
      CreditLedgerEntry.new(**e, balance: balance, by: creators[[ e[:source].class.name, e[:source].id ]])
    end
  end

  def name
    [ first_name, last_name ].compact.join(" ").presence || email
  end

  # The pizza kitchen dashboard (/admin/pizza, #489) is for pizza chefs like
  # Ezra and for admins. pizza_chef alone never opens ActiveAdmin.
  def pizza_kitchen_access?
    pizza_chef? || is_admin?
  end

  def sort_key
    [ last_name, email ].compact.join(" ").downcase
  end

  def order_for_menu(menu_id)
    # TODO: can an menu have more than one order?
    # menus/_order.json.jbuilder reads order_item.pickup_day for every line;
    # preload it so /menu.json doesn't run a query per pickup day (#378)
    menu_orders = orders.subscriber.where(menu_id: menu_id).includes(order_items: [ :item, :pickup_day ])
    if menu_orders.size > 1
      logger.warn "user=#{self.id} has more than 1 order for menu #{menu_id}"
    end
    menu_orders.last
  end

  def email_list
    [ email, additional_email ].filter(&:present?).join(", ")
  end

  #
  # vanity users
  #
  KYLE_EMAIL = "kyle.p.fritz@gmail.com"
  # Mail meant for Kyle alone (alerts, reports, feedback, test sends) goes to
  # User.kyle.email, never email_list: his additional_email is Meg's.
  def self.kyle
    User.find_by(email: KYLE_EMAIL)
  end
  MAYA_EMAIL = "mayapamela@gmail.com"
  RUSSELL_EMAIL = "trimmer.russell@gmail.com"
  SYSTEM_ID = 0
  def self.system
    User.find_by(id: SYSTEM_ID)
  end

  # A guest checking out from the marketplace, by card or a $0 order. Opting
  # into the mailing list subscribes them in MailerLite, once the guest is
  # committed: a guest rolled back (a card that needed 3D Secure, a sold-out
  # item) isn't subscribed, and isn't subscribed twice when they're created
  # again on the next try.
  def self.create_guest!(attrs)
    create!(attrs).tap do |user|
      if user.mailing_list?
        ActiveRecord.after_all_transactions_commit do
          _, message = MailerliteSubscriber.subscribe(user)
          ActiveAdmin::Comment.create!(body: message, namespace: "admin", resource: user, author: User.system)
        end
      end
    end
  end

  BULK_EMAIL_FLAGS = %i[receive_weekly_menu receive_havent_ordered_reminder receive_day_of_reminder].freeze

  # The mail service refused this address: it bounced or marked us as spam, so
  # the provider suppresses it (HttpsMailDelivery). Stop sending it the bulk
  # emails (weekly menu and reminders) and leave a comment on the member's
  # admin page saying why, so staff can fix the address. Returns the member
  # whose emails were turned off, or nil (no member, or already off).
  def self.mail_suppressed!(address, provider:, subject: nil)
    user = find_by(email: address.to_s.strip.downcase)
    return if user.nil? || BULK_EMAIL_FLAGS.none? { |flag| user[flag] }

    user.update!(BULK_EMAIL_FLAGS.index_with(false))
    ActiveAdmin::Comment.create!(
      namespace: "admin", resource: user, author: User.system,
      body: "Turned off the weekly menu and reminder emails: #{provider} refused to deliver to #{user.email} " \
            "because the address bounced or marked our email as spam (suppressed)" \
            "#{" while sending \"#{subject}\"" if subject.present?}. Fix the address, or check with them, " \
            "before turning emails back on."
    )
    user
  end

  # --- Customers without an email (pizza comps) ---
  #
  # The kitchen can comp pizza for someone who never gave an email. They still
  # need an account so their orders are theirs: it gets a placeholder address
  # on NO_EMAIL_DOMAIN (.invalid is reserved and never delivers), and
  # NoEmailInterceptor drops any mail to it. Comping them again with the same
  # phone finds the same account; once they give an email, #claim_email!
  # moves their orders to it.
  NO_EMAIL_DOMAIN = "no-email.invalid"

  def no_email?
    email.to_s.end_with?("@#{NO_EMAIL_DOMAIN}")
  end

  def self.no_email_address?(address)
    address.to_s.strip.downcase.end_with?("@#{NO_EMAIL_DOMAIN}")
  end

  # Digits only, without a leading US 1, so "(410) 555-1234" matches "4105551234"
  def self.phone_digits(phone)
    digits = phone.to_s.gsub(/\D/, "")
    digits.length == 11 && digits.start_with?("1") ? digits[1..] : digits
  end

  # An earlier no-email customer with this phone number, if any
  def self.find_no_email_by_phone(phone)
    digits = phone_digits(phone)
    return if digits.length < 7

    where("email LIKE ?", "%@#{NO_EMAIL_DOMAIN}")
      .where("regexp_replace(regexp_replace(COALESCE(phone, ''), '\\D', '', 'g'), '^1(\\d{10})$', '\\1') = ?", digits)
      .first
  end

  def self.create_no_email!(first_name:, last_name:, phone:)
    create!(first_name: first_name, last_name: last_name, phone: phone.presence,
            email: "pizza-#{SecureRandom.hex(6)}@#{NO_EMAIL_DOMAIN}",
            receive_weekly_menu: false, receive_havent_ordered_reminder: false,
            receive_day_of_reminder: false, mailing_list: false)
  end

  # A no-email customer gives their email. If a member already has it, their
  # orders move to that member and this placeholder account goes; otherwise
  # this account takes the email. Returns the account that has the orders now.
  def claim_email!(address)
    raise ArgumentError, "only a customer without an email can claim one" unless no_email?

    address = address.to_s.strip.downcase
    raise ActiveRecord::RecordInvalid.new(self) if address.blank? || User.no_email_address?(address)

    transaction do
      if (member = User.find_by(email: address))
        orders.update_all(user_id: member.id)
        member.update!(phone: phone) if member.phone.blank? && phone.present?
        orders.reset
        destroy!
        member
      else
        update!(email: address, receive_day_of_reminder: true)
        self
      end
    end
  end

  private

  # { [class name, id] => User } for whoever created each record, from its
  # PaperTrail create version. whodunnit is a free-form string, so one that
  # doesn't resolve to a user is left out.
  def record_creators(records)
    return {} if records.empty?

    by_type = records.group_by { |r| r.class.name }
    versions = by_type.map { |type, rs| PaperTrail::Version.where(event: "create", item_type: type, item_id: rs.map(&:id)) }
                      .reduce(:or).pluck(:item_type, :item_id, :whodunnit)
    users = User.where(id: versions.map(&:last).grep(/\A\d+\z/)).index_by { |u| u.id.to_s }
    versions.each_with_object({}) do |(type, id, whodunnit), creators|
      creators[[ type, id ]] = users[whodunnit] if users[whodunnit]
    end
  end
end
