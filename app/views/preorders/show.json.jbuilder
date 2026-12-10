# The pre-order page's data (#449, #489), and OrdersController's reply when a
# pre-order is placed (placed_order is then that order).
menu = @menu
placed_order = @placed_order
member = current_user
now = Time.zone.now

if menu
  json.menu do
    json.extract! menu, :id, :name, :menu_note, :opens_at, :max_per_order
    json.is_current menu.current?
    not_open_yet = menu.not_open_yet?
    ordering_closed = menu.pickup_days.any? ? menu.ordering_closed? : true
    json.not_open_yet not_open_yet
    json.ordering_closed ordering_closed
    # "opens_with_weekly_menu" until the week's regular menu is emailed, then
    # "open" until the last pickup day's deadline, then "closed"
    json.ordering_status(if ordering_closed then "closed" elsif not_open_yet then "opens_with_weekly_menu" else "open" end)
    # admins may order whatever the status, to test
    json.admin_can_order current_admin_user.present?
  end

  json.pickup_days menu.pickup_days do |pickup_day|
    json.extract! pickup_day, :id, :pickup_at, :pickup_end_at, :order_deadline_at, :slot_minutes, :slot_capacity
    json.ordering_closed now > pickup_day.order_deadline_at
    json.slots pickup_day.slots_with_remaining
  end

  # remaining: pizzas that may still have the topping, on that pickup day
  # (limit_period "night") or across the menu ("week"); null for no limit.
  # The top-level remaining is the first pickup day's.
  ordered_by_day = Modifier.ordered_counts_by_day(menu)
  first_day_id = menu.pickup_days.first&.id
  json.modifiers menu.modifiers do |modifier|
    json.extract! modifier, :id, :name, :price, :available, :limit_period
    json.limit modifier.limited? ? modifier.limit : nil
    json.remaining modifier.remaining(ordered_by_day, first_day_id)
    json.pickup_days menu.pickup_days do |pickup_day|
      json.id pickup_day.id
      json.remaining modifier.remaining(ordered_by_day, pickup_day.id)
    end
  end

  # Every pizza is offered on each pickup day; it has no stock of its own
  # (the slots and toppings cap it). available false: switched off tonight.
  # Paying with credits, a pie costs credits + ceil(toppings' dollars ÷
  # credit_value) (OrderPricing.preorder_credits).
  menu_items = menu.sorted_menu_items(includes: [ :menu_item_modifiers, { item: { image_attachment: :blob } } ])
  json.items menu_items do |menu_item|
    item = menu_item.item
    json.extract! item, :id, :name, :description, :price, :credits, :vegan
    json.credit_value item.credits.to_i.positive? ? (item.price / item.credits).round(2) : nil
    json.available menu_item.available
    json.image item.image_path
    json.modifier_ids menu_item.menu_item_modifiers.map(&:modifier_id)
    json.pickup_days menu.pickup_days do |pickup_day|
      json.id pickup_day.id
      json.remaining nil
    end
  end

  # The member's own orders on this menu: one per pickup time, and they may
  # have several.
  json.my_orders(member ? member.orders.where(menu: menu).includes(order_items: [ :item, :modifiers ]).order(:pickup_slot_at, :id) : []) do |order|
    json.extract! order, :id, :pickup_slot_at, :comments, :stripe_charge_amount
    json.pickup_day_id order.order_items.first&.pickup_day_id
    json.paid_with order.stripe_charge_amount.nil? ? "credits" : "card"
    json.credits order.stripe_charge_amount.nil? ? order.credits : 0
    json.items order.order_items do |order_item|
      json.name order_item.display_name
      json.extract! order_item, :quantity, :price
    end
  end
else
  json.menu nil
  json.pickup_days []
  json.modifiers []
  json.items []
  json.my_orders []
end

# The signed-in member (or one using their menu-email link): any member may
# pay with credits (#489) when their balance covers the order.
json.member do
  if member
    json.first_name member.first_name
    json.email member.email
    json.has_phone member.phone.present?
    json.credits member.credits
    json.can_pay_with_credits true
  else
    json.null!
  end
end

json.placed_order do
  if placed_order
    json.extract! placed_order, :id, :pickup_slot_at, :comments, :stripe_receipt_url, :stripe_charge_amount
    json.email placed_order.user.email
    json.paid_with placed_order.stripe_charge_amount.nil? ? "credits" : "card"
    json.credits placed_order.stripe_charge_amount.nil? ? placed_order.credits : 0
    json.items placed_order.order_items.includes(:item, :modifiers) do |order_item|
      json.name order_item.display_name
      json.extract! order_item, :quantity, :price, :credits
    end
  else
    json.null!
  end
end
