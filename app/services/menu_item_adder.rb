# Puts an item on a menu for the menu builder: an item that already exists, or
# a brand-new one made from item_attributes (name, description, price, credits,
# and a photo) in the same transaction, the way the pizza kitchen adds a pizza.
#
#   result = MenuItemAdder.call(menu: menu, item: item, pickup_day_ids: [ 1, 2 ])
#   result.ok?        # false when the item is already on the menu, or a new
#   result.error      #   item doesn't add up; nothing is saved then
#   result.errors     # { name: "Name is needed." } for a new item's fields
#   result.menu_item
#
# The new menu item goes at the end of the menu's sort order, on the pickup
# days given (only this menu's), with per-day limits if any.
class MenuItemAdder
  Result = Struct.new(:menu_item, :item, :error, :errors, keyword_init: true) do
    def ok?
      error.nil?
    end
  end

  def self.call(**args)
    new(**args).call
  end

  def initialize(menu:, item: nil, item_attributes: nil, image: nil, subscriber: nil, marketplace: nil,
                 pay_what_you_can: nil, pickup_day_ids: [], limits: {}, weekly_limit: nil, limit_type: nil,
                 sort_order: nil)
    @menu = menu
    @item = item
    @item_attributes = item_attributes&.to_h&.symbolize_keys
    @image = image
    @subscriber = subscriber.nil? ? true : subscriber
    @marketplace = marketplace.nil? ? true : marketplace
    @pay_what_you_can = pay_what_you_can.nil? ? true : pay_what_you_can
    @pickup_day_ids = Array(pickup_day_ids).map(&:to_i)
    @limits = (limits || {}).to_h.transform_keys(&:to_i)
    @weekly_limit = weekly_limit
    @limit_type = limit_type.presence || "day"
    @sort_order = sort_order
  end

  def call
    return failure("Limit type must be day or week.") unless MenuItem::LIMIT_TYPES.include?(@limit_type)
    return new_item_result if @item_attributes
    return failure("That item isn't in the item list anymore.") unless @item
    return failure("#{@item.name} is already on this menu.") if on_menu?(@item)

    Result.new(menu_item: add(@item), item: @item)
  rescue ActiveRecord::RecordInvalid => e
    failure(e.record.errors.full_messages.to_sentence)
  end

  private

  def new_item_result
    @item = Item.new(@item_attributes.slice(:name, :description, :price, :credits))
    # a starting stock count (Item#stock), from "create a new item"
    stock = @item_attributes[:stock].presence&.to_i
    @item.assign_attributes(stock: stock, stock_counted_from: Time.current) if stock
    @item.name = @item.name.to_s.squish
    errors = new_item_errors
    return Result.new(item: @item, error: errors.values.first, errors: errors) if errors.any?

    menu_item = nil
    Menu.transaction do
      @item.image = @image if @image
      @item.save!
      menu_item = add(@item)
    end
    Result.new(menu_item: menu_item, item: @item)
  end

  def new_item_errors
    errors = {}
    if @item.name.blank?
      errors[:name] = "Name is needed."
    elsif (twin = Item.active.where("LOWER(name) = ?", @item.name.downcase).first)
      errors[:name] = on_menu?(twin) ? "#{twin.name} is already on this menu." : "There's already an item called #{twin.name}. Add that one instead."
    end
    errors[:price] = "Price must be more than $0." unless @item.price.to_d.positive?
    errors[:credits] = "Credits must be 1 or more." unless @item.credits.to_i.positive?
    if @image && (problem = Item.photo_problem(@image))
      errors[:photo] = problem
    end
    errors
  end

  def on_menu?(item)
    @menu.menu_items.where(item_id: item.id).exists?
  end

  def add(item)
    menu_item = nil
    Menu.transaction do
      menu_item = @menu.menu_items.create!(
        item: item, subscriber: @subscriber, marketplace: @marketplace, pay_what_you_can: @pay_what_you_can,
        sort_order: @sort_order || next_sort_order, limit_type: @limit_type, weekly_limit: @weekly_limit
      )
      @menu.pickup_days.where(id: @pickup_day_ids).each do |pickup_day|
        menu_item.menu_item_pickup_days.create!(pickup_day: pickup_day, limit: @limits[pickup_day.id])
      end
    end
    @menu.menu_items.reset
    menu_item
  end

  # The end of the list. Items without a sort order come last when the menu is
  # shown (Menu#sorted_menu_items), so a new item numbered after the highest
  # sort order would jump ahead of them: number the whole menu 1..n first.
  def next_sort_order
    current = @menu.menu_items.reset.then { @menu.sorted_menu_items }
    if current.any? { |menu_item| menu_item.sort_order.nil? }
      current.each_with_index do |menu_item, index|
        # update_columns: tidying the order isn't an edit worth a version each
        menu_item.update_columns(sort_order: index + 1) unless menu_item.sort_order == index + 1
      end
      current.size + 1
    else
      (current.map(&:sort_order).max || 0) + 1
    end
  end

  def failure(message)
    Result.new(item: @item, error: message)
  end
end
