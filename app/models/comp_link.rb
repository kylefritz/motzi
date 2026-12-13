# A comp link: dollars Ezra (pizza) or the bakery (admins) gives someone as a
# link, usually to trade ("for the coffee beans"). The recipient opens
# /comp/<token>, gives their name and email, and the link is theirs: they
# spend it at checkout, across orders, until it's gone.
#
# kind says where it spends: "pizza" on pizza pre-order menus, "bakery" on
# the weekly and holiday menus. On the bakery's menus it only covers what
# Motzi makes (pay-what-you-can items), never a fixed-price item from a
# vendor or guest chef: the card always pays at least those
# (OrderPricing#comp_eligible_subtotal).
#
# What's left is the amount less its redemptions, one CompRedemption per
# order that spent some. Cancelling an order deletes its redemptions, so the
# comp comes back on its own. Spending locks the member's links
# (.redeem!), so two orders can't spend the same dollars.
class CompLink < ApplicationRecord
  KINDS = %w[pizza bakery].freeze

  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :claimed_by, class_name: "User", optional: true
  has_many :comp_redemptions, dependent: :restrict_with_error
  has_many :orders, through: :comp_redemptions

  has_paper_trail

  validates :token, presence: true, uniqueness: true
  validates :kind, inclusion: { in: KINDS }
  validates :amount, numericality: { greater_than: 0, less_than_or_equal_to: 500 }
  validates :note, :recipient_name, length: { maximum: 200 }

  before_validation { self.token ||= self.class.new_token }

  scope :pizza, -> { where(kind: "pizza") }
  scope :bakery, -> { where(kind: "bakery") }
  scope :active, -> { where(cancelled_at: nil) }
  scope :claimed, -> { where.not(claimed_at: nil) }
  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  # 128 random bits: the link is the only thing between a stranger and the
  # money, so it can't be guessed.
  def self.new_token
    SecureRandom.urlsafe_base64(16)
  end

  # The comp kind a menu spends from
  def self.kind_for(menu)
    menu.preorder? ? "pizza" : "bakery"
  end

  # Links of this member's that can still be spent on this kind of menu,
  # oldest first (the order they're spent in)
  def self.spendable(user, kind)
    return none unless user

    active.claimed.where(claimed_by: user, kind: kind).order(:id)
  end

  # Dollars the member may spend on this kind of menu
  def self.balance(user, kind)
    links = spendable(user, kind).to_a
    redeemed = redeemed_by_link(links.map(&:id))
    links.sum(BigDecimal("0")) { |link| [ link.amount - redeemed.fetch(link.id, 0), 0 ].max }
  end

  # { comp_link_id => dollars spent }
  def self.redeemed_by_link(ids)
    return {} if ids.empty?

    CompRedemption.where(comp_link_id: ids).group(:comp_link_id).sum(:amount)
  end

  # Spends `amount` of the member's comp on `order`, oldest link first. Runs
  # inside the order's transaction: the member's links are locked first, so a
  # second order spending at the same moment waits, then sees this one's
  # redemptions. Spends what's there, up to `amount`, and returns it (less
  # than asked only if the balance went down since it was read).
  def self.redeem!(user:, kind:, order:, amount:)
    amount = amount.to_d.round(2)
    return BigDecimal("0") unless amount.positive?

    links = spendable(user, kind).lock.to_a
    redeemed = redeemed_by_link(links.map(&:id))
    left = amount
    links.each do |link|
      break unless left.positive?

      available = link.amount - redeemed.fetch(link.id, 0)
      next unless available.positive?

      take = [ available, left ].min
      order.comp_redemptions.create!(comp_link: link, amount: take)
      left -= take
    end
    spent = amount - left
    order.update_columns(comp_amount: spent)
    spent
  end

  # The balance, read with the member's links locked (in the order's
  # transaction, before pricing it)
  def self.locked_balance(user, kind)
    spendable(user, kind).lock.load
    balance(user, kind)
  end

  def remaining
    [ amount - comp_redemptions.sum(:amount), 0 ].max
  end

  def claimed?
    claimed_at.present?
  end

  def cancelled?
    cancelled_at.present?
  end

  def pizza?
    kind == "pizza"
  end

  # :open (not claimed yet), :active, :used (nothing left) or :cancelled
  def status
    return :cancelled if cancelled?
    return :open unless claimed?

    remaining.positive? ? :active : :used
  end

  def status_label
    { open: "Not claimed yet", active: "Claimed", used: "Used up", cancelled: "Cancelled" }.fetch(status)
  end

  # Claims an open link for this member. Locked, so two people opening the
  # link at once can't both get it. True when it's this member's (now or
  # already), false when someone else has it or it was cancelled.
  def claim!(user)
    with_lock do
      if claimed?
        claimed_by_id == user.id
      elsif cancelled?
        false
      else
        update!(claimed_by: user, claimed_at: Time.current)
        true
      end
    end
  end

  def cancel!
    update!(cancelled_at: Time.current) unless cancelled?
  end

  # "Ezra sends you $40.00 of pizza from Motzi"
  def giver_name
    created_by&.first_name.presence || Setting.shop.name
  end

  # "pizza" or "bread"
  def what
    pizza? ? "pizza" : "bread"
  end

  def url
    Rails.application.routes.url_helpers.comp_link_url(token, **ApplicationMailer.default_url_options)
  end

  # Where the recipient orders: the Pizza tab, or the menu
  def menu_url_for(user)
    Rails.application.routes.url_helpers.current_menu_url(
      uid: user.hashid, anchor: (pizza? ? "pizza" : nil), **ApplicationMailer.default_url_options
    )
  end

  # The text to send with the link ("Text it")
  def message
    "#{recipient_name.present? ? "Hi #{recipient_name.split.first}! " : ''}" \
      "Here's #{ActiveSupport::NumberHelper.number_to_currency(amount)} of #{what} from #{Setting.shop.name}: #{url}"
  end

  def display_name
    "#{ActiveSupport::NumberHelper.number_to_currency(amount)} #{what} comp ##{id}"
  end
end
