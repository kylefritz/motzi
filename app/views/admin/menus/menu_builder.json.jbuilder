json.extract! @menu, :id

json.ordering_deadline_text ordering_deadline_text(@menu)

json.leadtime_hours Setting.leadtime_hours

# The week's Thursday: the date a first pickup day starts from in the builder
json.week_id @menu.week_id
json.default_pickup_date (Time.zone.from_week_id(@menu.week_id) + 4.days).to_date

# The menu item an add just made (menu_item / create_item), so the builder can
# scroll to it; null on every other response
json.added_menu_item_id @added_menu_item&.id

# The menus to copy from moved to copy_sources.json: 100 of them rode along on
# every edit. Kept as an empty list for a builder tab left open across the deploy.
json.recent_menus []

json.pickup_days @menu.pickup_days do |pickup_day|
  json.extract! pickup_day, :id, :pickup_at, :order_deadline_at, :deadline_text
  json.debug pickup_day.day_abbr
end

# How many of each item members have ordered from this menu, in one query
ordered_counts = @menu.order_items.group(:item_id).sum(:quantity)

builder_menu_items = @menu.sorted_menu_items(includes: [ { item: { image_attachment: :blob } }, { menu_item_pickup_days: :pickup_day } ])
# items with a stock (shared by every menu): sold since each was stocked
stock_sold = Item.sold_since_stocked(builder_menu_items.map(&:item))

json.menu_items builder_menu_items.map do |menu_item|
  item = menu_item.item

  json.menu_item_id menu_item.id
  json.item_id menu_item.item_id

  json.extract! item, :name, :description, :price, :credits
  json.image item.image_path

  json.extract! menu_item, :subscriber, :marketplace, :pay_what_you_can, :sort_order, :limit_type, :weekly_limit
  json.ordered_count ordered_counts.fetch(menu_item.item_id, 0)
  # the item's stock across every menu, and what's left of it (null: none)
  json.stock item.stock
  json.stock_left item.stock_left(stock_sold.fetch(item.id, 0))
  json.pickup_days menu_item.menu_item_pickup_days do |mi_pd|
    json.extract! mi_pd, :id, :limit, :pickup_day_id
    json.extract! mi_pd.pickup_day, :pickup_at, :order_deadline_at, :deadline_text
    json.debug mi_pd.pickup_day.day_abbr
  end
end
