# What the pizza kitchen has set by hand on one pickup time: how many of its
# places went to walk-ins (sold in person, on Square) and whether it's closed
# to online orders. Change it through PickupDay (add_walk_in!, close_slots!, …),
# which takes the same row lock as checkout.
class PickupSlotHold < ApplicationRecord
  belongs_to :pickup_day

  validates :walk_ins, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
end
