# A topping or other add-on for a pre-order menu's items (#449), e.g.
# "Pepperoni +$3". It belongs to one menu, so its stock limit is for that
# night across every pizza type that allows it; menu_item_modifiers say which
# types do (a specialty pie may not take pepperoni).
class Modifier < ApplicationRecord
  belongs_to :menu
  has_many :menu_item_modifiers, dependent: :destroy
  has_many :menu_items, through: :menu_item_modifiers
  # order_item_modifiers are what customers paid for: keep the modifier.
  has_many :order_item_modifiers, dependent: :restrict_with_error
  has_paper_trail

  default_scope { order(Arel.sql("COALESCE(modifiers.sort_order, 1000), modifiers.id")) }

  validates :name, presence: true
  validates :price, numericality: { greater_than_or_equal_to: 0 }
  validates :limit, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validate :menu_items_on_same_menu

  # Pizzas ordered with this modifier so far, by everyone.
  def ordered_count
    order_item_modifiers.joins(:order_item).sum("order_items.quantity")
  end

  # nil when unlimited
  def remaining(ordered = ordered_count)
    return if limit.nil?
    [ limit - ordered, 0 ].max
  end

  # "Pepperoni (+$3)"
  def label
    price.positive? ? "#{name} (+#{ActionController::Base.helpers.number_to_currency(price, strip_insignificant_zeros: true)})" : name
  end

  # { modifier id => pizzas ordered with it } for a menu
  def self.ordered_counts(menu)
    OrderItemModifier.joins(order_item: :order)
                     .where(orders: { menu_id: menu.id })
                     .group(:modifier_id)
                     .sum("order_items.quantity")
  end

  private

  def menu_items_on_same_menu
    return if menu_items.all? { |mi| mi.menu_id == menu_id }
    errors.add(:menu_items, "must be on the same menu as the topping")
  end
end
