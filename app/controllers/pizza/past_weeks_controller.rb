# Past weeks (#489): per pizza week, orders, pies by pizza, toppings, and
# credits spent vs card dollars.
class Pizza::PastWeeksController < Pizza::BaseController
  def index
    started = PickupDay.unscoped.where("pickup_at < ?", Time.zone.now).select(:menu_id)
    menus = PizzaKitchen.menus_newest_first.where(id: started).limit(26)
    @summaries = menus.map { |menu| PizzaKitchen.summary(menu) }
  end
end
