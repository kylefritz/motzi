# Pizzas (#489): a week's pies. Each is an Item (name, description, price,
# credits, vegan) on the week's menu as a fixed-price MenuItem, offered on
# every night. The on/off switch is menu_items.available. No per-pizza
# counts: pies sell until the pickup times fill or a topping runs out.
class Pizza::PizzasController < Pizza::BaseController
  before_action :load_menu
  before_action :load_menu_item, only: [ :edit, :update, :destroy, :toggle ]

  def new
    @item = Item.new(credits: 4, price: @menu.items.first&.price || 30)
    @menu_item = @menu.menu_items.new(item: @item)
    @modifier_ids = @menu.modifiers.map(&:id)
  end

  def create
    @item = Item.new(item_params)
    @menu_item = @menu.menu_items.new(item: @item, pay_what_you_can: false, subscriber: true, marketplace: true,
                                      sort_order: (@menu.menu_items.maximum(:sort_order) || 0) + 1)
    @modifier_ids = selected_modifier_ids
    return render(:new, status: :unprocessable_content) unless pizza_valid?

    @item.image = photo_param if photo_param
    Menu.transaction do
      @item.save!
      @menu_item.save!
      @menu_item.modifier_ids = @modifier_ids
    end
    redirect_to pizza_kitchen_week_path(@menu, anchor: "pizzas"), notice: "Added #{@item.name}."
  end

  def edit
    @item = @menu_item.item
    @modifier_ids = @menu_item.modifier_ids
  end

  # Prices on past orders are kept on the orders, so a new price only
  # changes what's ordered from now on.
  def update
    @item = @menu_item.item
    @item.assign_attributes(item_params)
    @modifier_ids = selected_modifier_ids
    return render(:edit, status: :unprocessable_content) unless pizza_valid?

    # A new photo replaces the old one (Active Storage purges it); "Remove
    # photo" without a new one takes it off.
    if photo_param
      @item.image = photo_param
    elsif params.dig(:pizza, :remove_photo) == "1"
      @item.image.purge_later
    end
    Menu.transaction do
      @item.save!
      @menu_item.modifier_ids = @modifier_ids
    end
    redirect_to pizza_kitchen_week_path(@menu, anchor: "pizzas"), notice: "Saved #{@item.name}."
  end

  # Only a pizza nobody has ordered this week comes off; otherwise switch it off.
  def destroy
    name = @menu_item.item.name
    if @menu.order_items.where(item_id: @menu_item.item_id).exists?
      redirect_to pizza_kitchen_week_path(@menu, anchor: "pizzas"), status: :see_other,
                  alert: "#{name} has orders this week, so it stays. Switch it off instead."
    else
      @menu_item.destroy!
      redirect_to pizza_kitchen_week_path(@menu, anchor: "pizzas"), status: :see_other, notice: "Took #{name} off this week."
    end
  end

  def toggle
    @menu_item.update!(available: !@menu_item.available)
    back_to_week_or_tonight(anchor: "pizzas")
  end

  private

  def load_menu_item
    @menu_item = @menu.menu_items.includes(:item).find(params[:id])
  end

  def item_params
    params.require(:pizza).permit(:name, :description, :price, :credits, :vegan)
  end

  def selected_modifier_ids
    ids = Array(params.dig(:pizza, :modifier_ids)).compact_blank.map(&:to_i)
    @menu.modifiers.where(id: ids).pluck(:id)
  end

  # The uploaded photo (a file field, never a string), if one was chosen
  def photo_param
    photo = params.dig(:pizza, :photo)
    photo if photo.is_a?(ActionDispatch::Http::UploadedFile)
  end

  def pizza_valid?
    @item.errors.clear
    @item.errors.add(:name, "is needed") if @item.name.blank?
    @item.errors.add(:price, "must be more than $0") unless @item.price.to_d.positive?
    @item.errors.add(:credits, "must be 1 or more") unless @item.credits.to_i.positive?
    check_photo(photo_param) if photo_param
    @item.errors.empty?
  end

  # A phone photo: a picture (judged by its bytes, not the name or the type
  # the browser sent) of 10 MB at most.
  def check_photo(photo)
    if photo.size > Item::PHOTO_MAX_BYTES
      return @item.errors.add(:base, "Photo is too big: #{Item::PHOTO_MAX_BYTES / 1.megabyte} MB at most.")
    end

    type = Marcel::MimeType.for(photo.tempfile, name: photo.original_filename, declared_type: photo.content_type)
    photo.tempfile.rewind
    return if Item::PHOTO_TYPES.include?(type)

    @item.errors.add(:base, "Photo needs to be a picture (JPEG, PNG, HEIC or WebP).")
  end
end
