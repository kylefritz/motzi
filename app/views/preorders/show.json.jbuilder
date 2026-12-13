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
    # a night past its deadline may still take orders during service
    ordering_closed = menu.pickup_days.any? ? menu.closed_to_members?(now) : true
    json.not_open_yet not_open_yet
    json.ordering_closed ordering_closed
    # "opens_with_weekly_menu" until the week's regular menu is emailed, then
    # "open" until the last pickup day's deadline, then "closed"
    json.ordering_status(if ordering_closed then "closed" elsif not_open_yet then "opens_with_weekly_menu" else "open" end)
    # admins may order whatever the status, to test; a pizza chef may try a
    # week before it opens (OrdersController#create)
    json.admin_can_order current_admin_user.present? || (pizza_previewer? && not_open_yet && !ordering_closed)
    # Ordering during service: on while some night is past its deadline and
    # still taking orders. The note is the chef's (menus.service_note).
    json.in_service menu.in_service?(now)
    json.service_note menu.service_note.presence
    json.service_cutoff_minutes menu.service_cutoff_minutes
  end

  json.pickup_days menu.pickup_days do |pickup_day|
    json.extract! pickup_day, :id, :pickup_at, :pickup_end_at, :order_deadline_at, :slot_minutes, :slot_capacity
    in_service = pickup_day.in_service?(now)
    json.ordering_closed !pickup_day.taking_orders?(now)
    json.in_service in_service
    # bookable: a member may book it now (never a time that has started;
    # during service only one at least the cutoff away). closesAt: during
    # service, when it stops taking orders, so the page can grey it out.
    json.slots pickup_day.slots_with_remaining do |slot|
      json.at slot[:at]
      json.remaining slot[:remaining]
      json.bookable pickup_day.bookable_slot?(slot[:at], now)
      json.closes_at(in_service ? pickup_day.service_closes_at(slot[:at]) : nil)
    end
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
    json.image item.photo_path
    json.modifier_ids menu_item.menu_item_modifiers.map(&:modifier_id)
    json.pickup_days menu.pickup_days do |pickup_day|
      json.id pickup_day.id
      json.remaining nil
    end
  end

  # The member's own orders on this menu: one per pickup time, and they may
  # have several. Editable until the order's pickup day closes (admins any
  # time); only a credit order can be cancelled here (a card one needs a
  # refund). items carry what the form needs to edit: the pizza and its
  # toppings, one entry per order item (each is one pie).
  my_orders = member ? member.orders.where(menu: menu).includes(order_items: [ :item, :modifiers, :pickup_day ]).order(:pickup_slot_at, :id) : []
  json.my_orders(my_orders) do |order|
    order_items = order.order_items.sort_by(&:id)
    day = order_items.first&.pickup_day
    # an order placed during service may change until service_edit_until
    in_grace = order.in_service_grace?(now)
    editable = day.present? && (current_admin_user.present? || now <= day.order_deadline_at || in_grace)
    json.extract! order, :id, :pickup_slot_at, :comments, :stripe_charge_amount, :comp_amount
    json.pickup_day_id day&.id
    json.paid_with order.paid_with
    json.credits order.stripe_charge_amount.nil? ? order.credits : 0
    json.editable editable
    json.editable_until(in_grace ? order.service_edit_until : nil)
    # a card order needs a refund; credits come back, a comp costs nothing,
    # and a comp link's dollars go back to the link
    json.cancellable editable && (order.stripe_charge_amount.nil? || order.comped? || order.comp_link_only? ||
                                  current_admin_user.present?)
    json.items order_items do |order_item|
      json.name order_item.display_name
      json.extract! order_item, :item_id, :quantity, :price
      json.modifier_ids order_item.modifiers.map(&:id).sort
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
# pay with credits (#489) when their balance covers the order, while
# Setting.pizza_credits is on (it's off for now: card only).
json.member do
  if member
    json.first_name member.first_name
    json.email member.email
    json.has_phone member.phone.present?
    json.credits member.credits
    json.can_pay_with_credits Setting.pizza_credits?
    # pizza on the house (users.free_pizza): "On the house" instead of paying
    json.free_pizza member.free_pizza?
    # comp link dollars left for pizza (CompLink), taken off at checkout
    json.comp_balance member.comp_balance("pizza")
  else
    json.null!
  end
end

json.placed_order do
  if placed_order
    json.extract! placed_order, :id, :pickup_slot_at, :comments, :stripe_receipt_url, :stripe_charge_amount, :comp_amount
    # placed during service: it may be changed until then
    json.editable_until(placed_order.in_service_grace?(now) ? placed_order.service_edit_until : nil)
    json.email placed_order.user.email
    json.paid_with placed_order.paid_with
    json.credits placed_order.stripe_charge_amount.nil? ? placed_order.credits : 0
    json.items placed_order.order_items.includes(:item, :modifiers).order(:id) do |order_item|
      json.name order_item.display_name
      json.extract! order_item, :quantity, :price, :credits
    end
  else
    json.null!
  end
end

# Set when this reply is for a cancelled order (OrdersController#update with an
# empty cart).
json.cancelled_order_id @cancelled_order_id

# Where to write when something can't be done here (a card order to cancel)
json.contact_email Setting.shop.email_reply_to

# The guest chef's logo: the site header shows it while the Pizza tab is open.
# One uploaded in the kitchen wins; else the Pizza Mazone logo we ship.
json.logo PizzaKitchen.logo_path || asset_path("pizza-mazone-logo.png")
