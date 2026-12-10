# Toppings (#489): a week's modifiers, the pizzas that can have each, its
# limit (none, per night or per week) and the available switch (86).
class Pizza::ToppingsController < Pizza::BaseController
  before_action :load_menu
  before_action :load_modifier, only: [ :edit, :update, :destroy, :toggle ]

  def new
    @modifier = @menu.modifiers.new(price: 2, menu_items: @menu.menu_items.to_a)
  end

  def create
    @modifier = @menu.modifiers.new(sort_order: (@menu.modifiers.unscope(:order).maximum(:sort_order) || 0) + 1)
    if save_topping
      redirect_to pizza_kitchen_week_path(@menu, anchor: "toppings"), notice: "Added #{@modifier.name}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if save_topping
      redirect_to pizza_kitchen_week_path(@menu, anchor: "toppings"), notice: "Saved #{@modifier.name}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  # A topping on someone's order can't be deleted; 86 it instead.
  def destroy
    name = @modifier.name
    if @modifier.destroy
      redirect_to pizza_kitchen_week_path(@menu, anchor: "toppings"), status: :see_other, notice: "Removed #{name}."
    else
      redirect_to pizza_kitchen_week_path(@menu, anchor: "toppings"), status: :see_other,
                  alert: "#{name} is on orders, so it stays. Switch it off to 86 it instead."
    end
  end

  # 86 it, or bring it back
  def toggle
    @modifier.update!(available: !@modifier.available)
    back_to_week_or_tonight(anchor: "toppings")
  end

  private

  def load_modifier
    @modifier = @menu.modifiers.find(params[:id])
  end

  # Assigning a saved topping's pizzas writes them right away, so a topping
  # that doesn't validate rolls them back.
  def save_topping
    saved = false
    Modifier.transaction do
      assign_topping
      saved = @modifier.save
      raise ActiveRecord::Rollback unless saved
    end
    saved
  end

  # The limit is a number only with Per night or Per week; No limit clears it.
  def assign_topping
    attrs = params.require(:topping).permit(:name, :price, :limit_period, :limit)
    period = attrs[:limit_period].presence
    ids = Array(params.dig(:topping, :menu_item_ids)).compact_blank.map(&:to_i)
    @modifier.assign_attributes(
      name: attrs[:name].to_s.strip,
      price: attrs[:price].presence || 0,
      limit_period: period,
      limit: period ? attrs[:limit].presence : nil,
      menu_items: @menu.menu_items.where(id: ids).to_a
    )
  end
end
