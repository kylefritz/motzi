# The baker's "What to bake" list: every pickup date across the given menus,
# with each item's quantity summed over the menus that share that date.
#
# Order:
#   - dates chronologically;
#   - items in the menu's own order (menu_items.sort_order, the order members
#     see on /menu). When a weekly and a holiday menu share a date, the first
#     menu passed in (the weekly one) comes first. Ties go by name.
#   - then items that were ordered but are no longer on the menu, by name;
#   - Pay It Forward last: it's a loaf for someone in need, not its own bake.
#
# Pizza is not here: pizza nights are PizzaKitchen.prep_for_days.
class BakeList
  Row = Struct.new(:item_id, :name, :quantity, keyword_init: true)
  Day = Struct.new(:date, :pickup_days, :rows, keyword_init: true) do
    def total = rows.sum(&:quantity)
    def holiday? = pickup_days.any? { |pd| pd.menu.holiday? }
    def holiday_only? = pickup_days.all? { |pd| pd.menu.holiday? }
  end

  NOT_ON_MENU = 1_000_000

  def self.for(menus)
    new(menus).days
  end

  def initialize(menus)
    @menus = Array(menus).compact
  end

  def days
    pickup_days_by_date = Hash.new { |h, k| h[k] = [] }
    counts_by_date = Hash.new { |h, k| h[k] = Hash.new(0) }

    @menus.each do |menu|
      menu_counts = menu.item_counts_by_pickup_day
      menu.pickup_days.each do |pd|
        date = pd.pickup_at.to_date
        pickup_days_by_date[date] << pd
        (menu_counts[pd.id] || {}).each { |item_id, qty| counts_by_date[date][item_id] += qty.to_i }
      end
    end

    item_ids = counts_by_date.values.flat_map(&:keys).uniq
    names = item_ids.any? ? Item.where(id: item_ids).pluck(:id, :name).to_h : {}
    positions = menu_positions

    pickup_days_by_date.keys.sort.map do |date|
      rows = counts_by_date[date].map do |item_id, qty|
        Row.new(item_id: item_id, name: names[item_id].to_s.strip, quantity: qty)
      end
      rows.sort_by! { |row| sort_key(row, positions) }
      Day.new(date: date, pickup_days: pickup_days_by_date[date], rows: rows)
    end
  end

  private

  # item_id => [menu rank, sort_order] from the first menu that lists it
  def menu_positions
    return {} if @menus.empty?
    rank = @menus.each_with_index.to_h { |m, i| [ m.id, i ] }
    MenuItem.where(menu_id: rank.keys).pluck(:menu_id, :item_id, :sort_order)
            .each_with_object({}) do |(menu_id, item_id, sort_order), positions|
      position = [ rank[menu_id], sort_order || NOT_ON_MENU ]
      positions[item_id] = position if positions[item_id].nil? || (position <=> positions[item_id]).negative?
    end
  end

  def sort_key(row, positions)
    pay_it_forward = row.item_id == Item::PAY_IT_FORWARD_ID ? 1 : 0
    position = positions[row.item_id] || [ @menus.size, NOT_ON_MENU ]
    [ pay_it_forward, *position, row.name.downcase ]
  end
end
