# A topping or other add-on for a pre-order menu's items (#449), e.g.
# "Pepperoni +$3". It belongs to one menu; menu_item_modifiers say which pizza
# types allow it (a specialty pie may not take pepperoni).
#
# Stock (#489): limit_period says what `limit` counts. nil is no limit (limit
# is ignored), "night" is pizzas per pickup day, "week" is pizzas across the
# whole menu. available = false switches it off for now (86).
class Modifier < ApplicationRecord
  LIMIT_PERIODS = %w[night week].freeze

  belongs_to :menu
  has_many :menu_item_modifiers, dependent: :destroy
  has_many :menu_items, through: :menu_item_modifiers
  # order_item_modifiers are what customers paid for: keep the modifier.
  has_many :order_item_modifiers, dependent: :restrict_with_error
  has_paper_trail

  default_scope { order(Arel.sql("COALESCE(modifiers.sort_order, 1000), modifiers.id")) }

  before_validation { self.limit_period = limit_period.presence }

  validates :name, presence: true
  validates :price, numericality: { greater_than_or_equal_to: 0 }
  validates :limit_period, inclusion: { in: LIMIT_PERIODS }, allow_nil: true
  validates :limit, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validate :limit_set_for_period
  validate :menu_items_on_same_menu

  def limited?
    limit_period.present? && limit.present?
  end

  # Pizzas still allowed this topping on a pickup day (any day, for a weekly
  # limit), or nil when it has no limit. counts is ordered_counts_by_day.
  def remaining(counts, pickup_day_id = nil)
    return unless limited?
    used =
      if limit_period == "week"
        counts.sum { |(modifier_id, _), n| modifier_id == id ? n : 0 }
      else
        counts.fetch([ id, pickup_day_id ], 0)
      end
    [ limit - used, 0 ].max
  end

  # "Pepperoni (+$3)"
  def label
    price.positive? ? "#{name} (+#{ActionController::Base.helpers.number_to_currency(price, strip_insignificant_zeros: true)})" : name
  end

  # "3 per night", "10 per week" or "no limit"
  def limit_label
    limited? ? "#{limit} per #{limit_period}" : "no limit"
  end

  # { modifier id => pizzas ordered with it } for a menu, every day together
  def self.ordered_counts(menu)
    ordered_counts_by_day(menu).each_with_object(Hash.new(0)) do |((modifier_id, _), n), counts|
      counts[modifier_id] += n
    end
  end

  # { [modifier id, pickup day id] => pizzas ordered with it } for a menu
  def self.ordered_counts_by_day(menu)
    OrderItemModifier.joins(order_item: :order)
                     .where(orders: { menu_id: menu.id })
                     .group(:modifier_id, "order_items.pickup_day_id")
                     .sum("order_items.quantity")
  end

  private

  def limit_set_for_period
    return if limit_period.blank? || limit.to_i.positive?
    errors.add(:limit, "must be more than 0 for a per-#{limit_period} limit (or pick No limit)")
  end

  def menu_items_on_same_menu
    return if menu_items.all? { |mi| mi.menu_id == menu_id }
    errors.add(:menu_items, "must be on the same menu as the topping")
  end
end
