# A modifier chosen on one order line (#449). price is a snapshot, like
# OrderItem's, so repricing a topping never changes past orders.
class OrderItemModifier < ApplicationRecord
  belongs_to :order_item
  belongs_to :modifier
  has_paper_trail on: VersionPolicy::CHANGES_ONLY_EVENTS

  before_validation(on: :create) { self.price ||= modifier&.price }
end
