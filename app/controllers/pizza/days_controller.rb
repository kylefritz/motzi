# Days & times (#489): a pizza week's nights (pickup days) with their
# pickup times.
class Pizza::DaysController < Pizza::BaseController
  before_action :load_menu
  before_action :load_day, only: [ :edit, :update, :destroy ]

  def new
    @form = PizzaKitchen::DayForm.for_new(@menu)
    @day = @menu.pickup_days.new
  end

  def create
    @day = @menu.pickup_days.new
    @form = PizzaKitchen::DayForm.new(day_params)
    if @form.save(@day)
      redirect_to pizza_kitchen_week_path(@menu, anchor: "days"), notice: "Added #{@day.long_name}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @form = PizzaKitchen::DayForm.from_day(@day)
  end

  def update
    @form = PizzaKitchen::DayForm.new(day_params)
    if @form.save(@day)
      redirect_to pizza_kitchen_week_path(@menu, anchor: "days"), notice: "Saved #{@day.long_name}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  # A night with orders can't go (PickupDay refuses).
  def destroy
    if @day.destroy
      redirect_to pizza_kitchen_week_path(@menu, anchor: "days"), notice: "Removed #{@day.long_name}.", status: :see_other
    else
      redirect_to pizza_kitchen_week_path(@menu, anchor: "days"), alert: @day.errors.full_messages.to_sentence, status: :see_other
    end
  end

  private

  def load_day
    @day = @menu.pickup_days.find(params[:id])
  end

  def day_params
    params.require(:day).permit(:date, :start_time, :end_time, :close_time, :close_days_before, :slot_minutes, :slot_capacity)
  end
end
