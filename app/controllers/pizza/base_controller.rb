# Ezra's pizza kitchen at /pizza/admin (#489): server-rendered pages for a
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

  # The header shows the week's name (Pizza Mazone)
  def kitchen_title
    @menu&.name.presence || PizzaKitchen.default_menu&.name.presence || "Pizza night"
  end
  helper_method :kitchen_title

  # A kitchen page to go back to after a switch: a path under /pizza/admin,
  # with an optional simple query and anchor. Anything else (another site,
  # "//host", a backslash, a newline) is ignored.
  KITCHEN_RETURN_TO = %r{\A/pizza/admin(?:/[\w\-/]*)?(?:\?[\w=&\-]*)?(?:#[\w\-]*)?\z}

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
