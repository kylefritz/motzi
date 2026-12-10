# What to make: the pizza kitchen's prep list, like the bread "What to bake"
# cards on the admin dashboard. One card per pizza night this week and next
# with pies by pizza, toppings needed and their stock, and the 86 switches.
# ?print=1 is the same list without switches or nav, ready to print; add
# day=<id> to print one night.
class Pizza::PrepController < Pizza::BaseController
  def show
    @print = params[:print].present?
    days = if params[:day].present?
      [ PickupDay.joins(:menu).where(menus: { menu_type: "preorder" }).find(params[:day]) ]
    else
      PizzaKitchen.prep_days
    end
    @preps = PizzaKitchen.prep_for_days(days)
  end
end
