# Accounting: one pizza week at a time, with earlier/later links. Pies and
# toppings by type with their dollars, the week's sales (by card and with
# credits), Motzi's cut and the chef's payout (PizzaKitchen.accounting). The
# chef sees it; only admins change the cut, for a week or for new weeks.
class Pizza::AccountingController < Pizza::BaseController
  before_action :forbid_unless_admin!, only: :update

  def show
    @menu = params[:week].present? ? PizzaKitchen.menus.find(params[:week]) : PizzaKitchen.default_accounting_menu
    return redirect_to(pizza_kitchen_path, alert: "No pizza weeks yet.") unless @menu

    @accounting = PizzaKitchen.accounting(@menu)
    @earlier, @later = PizzaKitchen.neighbors(@menu)
  end

  # Admins: this week's cut, and optionally the default for new weeks
  def update
    menu = PizzaKitchen.menus.find(params[:id])
    percent = params.require(:accounting).permit(:motzi_cut_percent)[:motzi_cut_percent]
    if menu.update(motzi_cut_percent: percent)
      Setting.pizza_motzi_cut_percent = menu.motzi_cut_percent.to_f if params.dig(:accounting, :default) == "1"
      redirect_to pizza_kitchen_accounting_path(week: menu.id), status: :see_other,
                  notice: "Motzi's cut for #{PizzaKitchen.week_label(menu).sub('Week of ', 'the week of ')} is #{helpers.number_to_percentage(menu.motzi_cut_percent, strip_insignificant_zeros: true)}."
    else
      redirect_to pizza_kitchen_accounting_path(week: menu.id), status: :see_other,
                  alert: "The cut should be a percent from 0 to 100."
    end
  end
end
