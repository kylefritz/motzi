# Menus the builder can copy from (newest first), loaded once per page instead
# of with every edit. suggested_id is last week's menu: the newest one of the
# same type before this menu's week that has items.
json.menus @sources do |menu|
  json.extract! menu, :id, :name, :week_id
  json.pickup_days_label menu.pickup_days.map(&:day_abbr).join(", ")
  json.item_count @item_counts.fetch(menu.id, 0)
end
json.suggested_id @suggested&.id
