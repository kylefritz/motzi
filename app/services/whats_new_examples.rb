# frozen_string_literal: true

# Picks a real example of a feature for What's New, per reader. A hardcoded
# id in config/whats_new.yml can be deleted or turn into a record that no
# longer shows the feature, so an entry names the kind of example and this
# finds one. Nil when there is none, and the entry falls back to its href.
#
#   stocked_item     an item whose stock is counted (its admin page has the Stock panel)
#   movable_order    a recent bread order whose items can move to another pickup day
#   current_menu     the menu builder for this week's menu (Setting.menu_id)
#   movable_pickup_list  a pickup list whose rows offer "Move to <next day>" (not a menu's last day)
#   mixed_order      the newest holiday order paid partly with credits, partly by card
#   own_member_page  the reader's own member page in admin (every member page has the Credits panel)
#   whats_new_page   the reader's own What's New page (the pizza kitchen's tab for a chef)
#   own_user_edit    the reader's own account form in admin (where Free pizza is)
class WhatsNewExamples
  KINDS = %w[stocked_item movable_order current_menu pickup_list movable_pickup_list mixed_order own_member_page whats_new_page
             own_user_edit].freeze

  def initialize(user)
    @user = user
  end

  def href_for(entry)
    return nil if entry.example.blank?

    case entry.example
    when "stocked_item" then (item = stocked_item) && "/admin/items/#{item.id}"
    when "movable_order" then (order = movable_order) && "/admin/orders/#{order.id}"
    when "current_menu" then (menu = current_menu) && "/admin/menus/#{menu.id}"
    when "pickup_list" then (day = pickup_list) && "/admin/pickup_days/#{day.id}"
    when "movable_pickup_list" then (day = movable_pickup_list) && "/admin/pickup_days/#{day.id}"
    when "mixed_order" then (order = mixed_order) && "/admin/orders/#{order.id}"
    when "own_member_page" then @user && "/admin/users/#{@user.id}"
    when "whats_new_page" then @user&.is_admin? ? "/admin/whats_new" : "/admin/pizza/whats_new"
    when "own_user_edit" then @user && "/admin/users/#{@user.id}/edit"
    else raise ArgumentError, "unknown What's New example #{entry.example.inspect}"
    end
  end

  private

  # An item being counted; any item's page has the Stock panel (with "start
  # counting"), so the newest active item will do when none is.
  def stocked_item
    Item.unscoped.where.not(stock: nil).order(:id).first || Item.unscoped.active.order(id: :desc).first
  end

  # The admin order page's Items editor shows for an order on a bread or
  # holiday menu; one with more than one pickup day shows off moving a line.
  def movable_order
    menu = current_menu
    return if menu.nil? || menu.preorder? || menu.pickup_days.size < 2

    menu.orders.joins(:order_items).distinct.reorder("orders.created_at DESC").first
  end

  # A pickup list with people on it (an empty one has no tally to show): the
  # next pickup day anyone ordered for, or else the latest one.
  def pickup_list
    with_orders = PickupDay.unscoped.where(id: OrderItem.select(:pickup_day_id))
    with_orders.where(pickup_at: Time.zone.now.beginning_of_day..).order(:pickup_at).first ||
      with_orders.order(pickup_at: :desc).first
  end

  # A pickup list with people on it and a later day to move them to (#608):
  # the next such day, else the latest
  def movable_pickup_list
    with_orders = PickupDay.unscoped.includes(:menu).where(id: OrderItem.select(:pickup_day_id))
    upcoming = with_orders.where(pickup_at: Time.zone.now.beginning_of_day..).order(:pickup_at).limit(10)
    past = with_orders.where(pickup_at: ...Time.zone.now.beginning_of_day).order(pickup_at: :desc).limit(10)
    (upcoming.to_a + past.to_a).find { |day| PickupMove.next_day(day) }
  end

  # A card order with credit-paid lines ("Apply credits" on a holiday menu)
  def mixed_order
    Order.where.not(stripe_charge_amount: nil)
      .where(id: OrderItem.where(paid_with_credits: true).select(:order_id))
      .order(created_at: :desc).first
  end

  # This week's menu (Menu.current raises when the setting points nowhere).
  def current_menu
    Menu.find_by(id: Setting.menu_id) if Setting.menu_id.present?
  end
end
