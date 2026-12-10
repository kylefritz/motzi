# Tonight (#489): one pizza night in service. Pies booked and picked up,
# labels, 86 switches for every pizza and topping, and the pickups by time
# with a Picked up toggle per order.
class Pizza::TonightController < Pizza::BaseController
  def show
    picked = picked_menu
    @day = if params[:day].present? then preorder_days.find(params[:day])
    elsif picked then PizzaKitchen.default_day_in(picked)
    else PizzaKitchen.default_day
    end
    unless @day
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
  end

  # Toggles orders.picked_up_at
  def picked_up
    order = Order.joins(:menu).where(menus: { menu_type: "preorder" }).find(params[:id])
    order.update!(picked_up_at: order.picked_up_at ? nil : Time.zone.now)
    day_id = params[:day_id].presence || order.order_items.first&.pickup_day_id
    redirect_to pizza_kitchen_tonight_path(day: day_id, anchor: "order-#{order.id}"), status: :see_other
  end

  private

  def preorder_days
    PickupDay.joins(:menu).where(menus: { menu_type: "preorder" })
  end
end
