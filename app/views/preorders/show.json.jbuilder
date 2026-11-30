# The pre-order page's data (#449), and OrdersController's reply when a
# pre-order is placed (placed_order is then that order).
menu = @menu
placed_order = @placed_order

if menu
  json.menu do
    json.extract! menu, :id, :name, :menu_note, :opens_at, :max_per_order
    json.is_current menu.current?
    json.not_open_yet menu.not_open_yet?
    json.ordering_closed menu.pickup_days.any? ? menu.ordering_closed? : true
  end

  ordered = menu.item_counts
  json.pickup_days menu.pickup_days do |pickup_day|
    json.extract! pickup_day, :id, :pickup_at, :pickup_end_at, :order_deadline_at
    json.slots pickup_day.slots_with_remaining
  end

  modifier_ordered = Modifier.ordered_counts(menu)
  json.modifiers menu.modifiers do |modifier|
    json.extract! modifier, :id, :name, :price
    json.remaining modifier.remaining(modifier_ordered.fetch(modifier.id, 0))
  end

  menu_items = menu.sorted_menu_items(includes: [ :menu_item_modifiers, :menu_item_pickup_days, { item: { image_attachment: :blob } } ])
  json.items menu_items do |menu_item|
    item = menu_item.item
    json.extract! item, :id, :name, :description, :price
    json.image item.image_path
    json.modifier_ids menu_item.menu_item_modifiers.map(&:modifier_id)
    json.pickup_days menu_item.menu_item_pickup_days do |mi_pd|
      json.id mi_pd.pickup_day_id
      # nil: no limit of its own (the slots still cap it)
      json.remaining mi_pd.limit && [ mi_pd.limit - ordered.dig(item.id, mi_pd.pickup_day_id).to_i, 0 ].max
    end
  end
else
  json.menu nil
  json.pickup_days []
  json.modifiers []
  json.items []
end

json.placed_order do
  if placed_order
    json.extract! placed_order, :id, :pickup_slot_at, :comments, :stripe_receipt_url, :stripe_charge_amount
    json.email placed_order.user.email
    json.items placed_order.order_items.includes(:item, :modifiers) do |order_item|
      json.name order_item.display_name
      json.extract! order_item, :quantity, :price
    end
  else
    json.null!
  end
end
