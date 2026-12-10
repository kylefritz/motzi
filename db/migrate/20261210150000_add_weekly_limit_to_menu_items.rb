# A bread item's limit counts per pickup day (menu_item_pickup_days.limit,
# the default) or across the whole week (menu_items.weekly_limit).
class AddWeeklyLimitToMenuItems < ActiveRecord::Migration[8.1]
  def change
    add_column :menu_items, :limit_type, :string, default: "day", null: false
    add_column :menu_items, :weekly_limit, :integer
  end
end
