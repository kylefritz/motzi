# Pizza box labels (#489): one per pie for a night, laid out for an Avery
# sheet (PizzaKitchen::SHEETS), ready to print.
class Pizza::LabelsController < Pizza::BaseController
  layout "pizza_labels"

  def show
    @day = params[:day].present? ? preorder_days.find(params[:day]) : PizzaKitchen.default_day
    return redirect_to_start_a_week if !@day && PizzaKitchen.menus.none?
    return redirect_to(pizza_kitchen_path, alert: "No pizza nights yet.") unless @day

    @menu = @day.menu
    @sheet_id = PizzaKitchen::SHEETS.key?(params[:sheet]) ? params[:sheet] : PizzaKitchen::DEFAULT_SHEET
    @sheet = PizzaKitchen::SHEETS.fetch(@sheet_id)
    @labels = PizzaKitchen.labels_for(@day)
    @pages = @labels.each_slice(@sheet[:per_sheet]).to_a
  end

  private

  def preorder_days
    PickupDay.joins(:menu).where(menus: { menu_type: "preorder" })
  end
end
