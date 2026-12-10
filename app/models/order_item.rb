class OrderItem < ApplicationRecord
  belongs_to :item
  belongs_to :order
  belongs_to :pickup_day
  has_many :order_item_modifiers, dependent: :destroy
  has_many :modifiers, through: :order_item_modifiers
  has_paper_trail on: VersionPolicy::CHANGES_ONLY_EVENTS

  # credits/price are immutable snapshots of the item's pricing at order time,
  # so later repricing an item never changes past order totals or balances (#170).
  # A line with modifiers (pizza toppings, #449) costs the item plus them.
  before_validation :snapshot_item_pricing, on: :create

  def snapshot_item_pricing
    return if item.blank?
    self.credits ||= item.credits
    self.price ||= item.price + modifiers.to_a.sum(BigDecimal("0"), &:price)
    self.modifier_names ||= modifiers.sort_by { |m| [ m.sort_order || 1000, m.id ] }.map(&:name).join(", ").presence
  end

  def name
    "OrderItem ##{id} in Order ##{order_id}"
  end

  # "Plain Red + Pepperoni, Basil"
  def display_name
    modifier_names.present? ? "#{item.name} + #{modifier_names}" : item.name
  end

  def day
    self.pickup_day.day_str
  end

  def pay_it_forward?
    self.item_id == Item::PAY_IT_FORWARD_ID
  end
end
