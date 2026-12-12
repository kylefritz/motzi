# Ezra's pizza kitchen at /admin/pizza (#489): server-rendered pages for a
# pizza chef (users.pizza_chef) or an admin. Not ActiveAdmin: a pizza chef
# never gets /admin.
class Pizza::BaseController < ApplicationController
  # ApplicationController skips the CSRF check for the member site; these
  # pages change menus and orders, so it's back on (as for /admin).
  protect_from_forgery with: :exception, prepend: true

  before_action :redirect_unless_pizza_kitchen!

  layout "pizza_kitchen"

  private

  # Admin-only kitchen actions (emailing a week, changing Motzi's cut)
  def forbid_unless_admin!
    head :forbidden unless current_user&.is_admin?
  end

  # The pizza week in the URL (:week_id), only ever a pre-order menu
  def load_menu
    @menu = PizzaKitchen.menus.find(params[:week_id] || params[:id])
  end

  # The week chosen in the shared week picker (?week=<menu id>), if any
  def picked_menu
    PizzaKitchen.menus.find(params[:week]) if params[:week].present?
  end

  # The shared week picker's choices: the newest 20 pizza weeks, plus the
  # one on screen if it's older.
  def kitchen_weeks
    weeks = PizzaKitchen.menus_newest_first.limit(20).to_a
    weeks << @menu if @menu && !weeks.include?(@menu)
    weeks
  end
  helper_method :kitchen_weeks

  # The week Ezra is working on; the picker warns when another is on screen
  def kitchen_current_menu
    return @kitchen_current_menu if defined?(@kitchen_current_menu)
    @kitchen_current_menu = PizzaKitchen.default_menu
  end
  helper_method :kitchen_current_menu

  # Each tab's page for a pizza week: the week picker and the tabs keep the
  # week when you switch.
  def kitchen_tab_path(tab, menu)
    case tab
    when "week" then menu ? pizza_kitchen_week_path(menu) : pizza_kitchen_path
    when "prep" then pizza_kitchen_prep_path(week: menu&.id)
    when "tonight" then pizza_kitchen_tonight_path(week: menu&.id)
    when "accounting" then pizza_kitchen_accounting_path(week: menu&.id)
    end
  end
  helper_method :kitchen_tab_path

  # Before the first pizza week there's nothing for Orders, Labels or
  # Accounting to show: send the chef to start one, with a nudge rather than
  # a red error (it isn't one).
  def redirect_to_start_a_week
    redirect_to new_pizza_kitchen_week_path,
                notice: "No pizza weeks yet. Start one here, then add a night, pizzas and toppings."
  end

  # The header shows the week's name (Pizza Mazone)
  def kitchen_title
    @menu&.name.presence || PizzaKitchen.default_menu&.name.presence || "Pizza night"
  end
  helper_method :kitchen_title

  # A kitchen page to go back to after a switch: a path under /admin/pizza,
  # with an optional simple query and anchor. Anything else (another site,
  # "//host", a backslash, a newline) is ignored.
  KITCHEN_RETURN_TO = %r{\A/admin/pizza(?:/[\w\-/]*)?(?:\?[\w=&\-]*)?(?:#[\w\-]*)?\z}

  def kitchen_return_to
    path = params[:return_to].to_s
    path if path.match?(KITCHEN_RETURN_TO)
  end

  # After a switch on the What to make page (return_to) or the Tonight page
  # (day_id), go back there; otherwise to the week.
  def back_to_week_or_tonight(anchor:)
    return redirect_to(kitchen_return_to, status: :see_other) if kitchen_return_to

    day = @menu.pickup_days.find_by(id: params[:day_id]) if params[:day_id].present?
    if day
      redirect_to pizza_kitchen_tonight_path(day: day.id, anchor: "stock"), status: :see_other
    else
      redirect_to pizza_kitchen_week_path(@menu, anchor: anchor), status: :see_other
    end
  end
end
