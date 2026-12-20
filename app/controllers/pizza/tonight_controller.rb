# Tonight (#489): one pizza night in service. Pies booked and picked up,
# labels, 86 switches for every pizza and topping, and the pickups by time
# with a Picked up toggle per order. Orders placed during service show as
# NEW until someone in the kitchen taps them (orders.kitchen_seen_at, kept on
# the server so every phone in the kitchen agrees); the page refreshes itself
# (lib/kitchenRefresh) so they turn up without a reload.
class Pizza::TonightController < Pizza::BaseController
  def show
    picked = picked_menu
    @day = if params[:day].present? then preorder_days.find(params[:day])
    elsif picked then PizzaKitchen.default_day_in(picked)
    else PizzaKitchen.default_day
    end
    unless @day
      return redirect_to_start_a_week if PizzaKitchen.menus.none?
      return redirect_to(picked ? pizza_kitchen_week_path(picked) : pizza_kitchen_path,
                         alert: "No pizza nights #{picked ? 'that week' : 'yet'}. Add one under Days & times.")
    end

    @menu = @day.menu
    @days = @menu.pickup_days.to_a
    @orders = PizzaKitchen.orders_for(@day)
    @slots = PizzaKitchen.slots_for(@day, @orders)
    @booked = @orders.sum { |o| PizzaKitchen.pie_count(o, @day) }
    @picked_up = @orders.select(&:picked_up_at).sum { |o| PizzaKitchen.pie_count(o, @day) }
    @room = PizzaKitchen.day_room(@day)
    @menu_items = @menu.sorted_menu_items(includes: :item)
    @booked_by_item = OrderItem.joins(:order).where(orders: { menu_id: @menu.id }, pickup_day_id: @day.id)
                               .group(:item_id).sum(:quantity)
    @modifiers = @menu.modifiers.to_a
    @ordered_by_day = Modifier.ordered_counts_by_day(@menu)
    @statuses = @slots.filter_map(&:status)
    @ended = (@day.pickup_end_at || @day.pickup_at.end_of_day) < Time.zone.now
    @new_orders = @orders.select(&:kitchen_new?)
  end

  # Toggles orders.picked_up_at. A pickup is seen, too.
  def picked_up
    order = preorders.find(params[:id])
    now = Time.zone.now
    order.update!(picked_up_at: order.picked_up_at ? nil : now, kitchen_seen_at: order.kitchen_seen_at || now)
    day_id = params[:day_id].presence || order.order_items.first&.pickup_day_id
    redirect_to pizza_kitchen_tonight_path(day: day_id, anchor: "order-#{order.id}"), status: :see_other
  end

  # The kitchen has seen an order placed during service: its NEW badge goes
  def seen
    order = preorders.find(params[:id])
    order.update!(kitchen_seen_at: Time.zone.now) unless order.kitchen_seen_at
    day_id = params[:day_id].presence || order.order_items.first&.pickup_day_id
    redirect_to pizza_kitchen_tonight_path(day: day_id, anchor: "order-#{order.id}"), status: :see_other
  end

  # Moves an order to another pickup time on its night. The kitchen may put
  # more pies at a time than it holds online (a customer called, two friends
  # want to come together): only the member checkout enforces slot_capacity.
  # With email=1 the member gets their confirmation again, with the new time.
  def move
    order = preorders.find(params[:id])
    day = order.order_items.first&.pickup_day
    requested = Time.zone.parse(params[:pickup_slot_at].to_s) if params[:pickup_slot_at].present?
    slot = requested && day&.slot_times&.find { |t| t.to_i == requested.to_i }
    back = pizza_kitchen_tonight_path(day: day&.id, anchor: "order-#{order.id}")
    return redirect_to(back, alert: "Pick one of the night's pickup times.", status: :see_other) unless slot

    name = PizzaKitchen.short_name(order.user)
    time = PizzaKitchen.short_time(slot)
    if order.pickup_slot_at.to_i == slot.to_i
      return redirect_to(back, notice: "#{name} is already at #{time}.", status: :see_other)
    end

    order.update!(pickup_slot_at: slot)
    emailed = params[:email] == "1"
    ConfirmationMailer.with(order: order).order_email.deliver_later if emailed
    logger.info "[pizza] moved order_id=#{order.id} to=#{slot.iso8601} emailed=#{emailed}"

    status = day.slot_statuses.find { |s| s.at == slot }
    message = "Moved #{name} to #{time}"
    message += status.over.positive? ? " (#{status.taken} pies, #{status.over} over)" : ""
    message += emailed ? ". We emailed them the new time." : "."
    redirect_to back, notice: message, status: :see_other
  end

  private

  def preorders
    Order.joins(:menu).where(menus: { menu_type: "preorder" })
  end

  def preorder_days
    PickupDay.joins(:menu).where(menus: { menu_type: "preorder" })
  end
end
