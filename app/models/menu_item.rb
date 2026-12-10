class MenuItem < ApplicationRecord
  # How an item's limit counts: "day" (the default) is a limit per pickup day,
  # set on each menu_item_pickup_day; "week" is one weekly_limit shared by every
  # pickup day. The per-day limits are kept while an item is weekly, so
  # switching back restores them.
  LIMIT_TYPES = %w[day week].freeze

  belongs_to :item
  belongs_to :menu
  has_many :menu_item_pickup_days, dependent: :destroy
  has_many :menu_item_modifiers, dependent: :destroy
  has_many :modifiers, through: :menu_item_modifiers
  has_paper_trail on: VersionPolicy::CHANGES_ONLY_EVENTS

  validates :limit_type, inclusion: { in: LIMIT_TYPES }
  validates :weekly_limit, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true

  def weekly_limit?
    limit_type == "week"
  end

  # The weekly limit when it applies, else nil (no weekly limit). 0 is sold out.
  def active_weekly_limit
    weekly_limit if weekly_limit?
  end
end
