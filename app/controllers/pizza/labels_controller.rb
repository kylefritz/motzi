# Pizza box labels (#489): one per pie for a night, laid out for an Avery
# sheet (PizzaKitchen::SHEETS). The page is a preview with how to print;
# labels.pdf is what gets printed (PizzaKitchen::LabelsPdf), and
# labels.pdf?test=1 is the sheet's outlines, to check on plain paper.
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

    respond_to do |format|
      format.html
      format.pdf { send_labels_pdf }
    end
  end

  private

  def send_labels_pdf
    pdf = PizzaKitchen::LabelsPdf.new(@sheet_id)
    if params[:test] == "1"
      send_data pdf.test_sheet, type: "application/pdf", disposition: "inline", filename: "test-sheet-#{@sheet_id}.pdf"
    elsif @labels.empty?
      redirect_to pizza_kitchen_labels_path(day: @day.id, sheet: @sheet_id)
    else
      send_data pdf.render(@labels), type: "application/pdf", disposition: "inline",
                                     filename: "pizza-labels-#{@day.pickup_at.to_date.iso8601}.pdf"
    end
  end

  def preorder_days
    PickupDay.joins(:menu).where(menus: { menu_type: "preorder" })
  end
end
