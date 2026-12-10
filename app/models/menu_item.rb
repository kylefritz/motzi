class MenuItem < ApplicationRecord
  belongs_to :item
  belongs_to :menu
  has_many :menu_item_pickup_days, dependent: :destroy
  has_many :menu_item_modifiers, dependent: :destroy
  has_many :modifiers, through: :menu_item_modifiers
  has_paper_trail on: VersionPolicy::CHANGES_ONLY_EVENTS
end
