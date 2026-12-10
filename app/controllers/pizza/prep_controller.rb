# Prep: the pizza kitchen's prep list, like the bread "What to bake" cards on
# the admin dashboard. One card per night of the week in the week picker
# (?week=, else the week Ezra is working on) with pies by pizza, toppings
# needed and their stock, and the 86 switches. ?print=1 is the same list
# without switches or nav, ready to print; add day=<id> to print one night.
class Pizza::PrepController < Pizza::BaseController
  def show
    @print = params[:print].present?
    if params[:day].present?
      day = PickupDay.joins(:menu).where(menus: { menu_type: "preorder" }).find(params[:day])
      @menu = day.menu
      days = [ day ]
    else
      @menu = picked_menu || PizzaKitchen.default_menu
      days = @menu ? @menu.pickup_days.to_a : []
    end
    @preps = PizzaKitchen.prep_for_days(days)
  end
end
