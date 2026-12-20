# Ezra's pizza kitchen at /admin/pizza (#489): which pizza week to show, its
# status, copying last week, tonight's pickups, box labels and past weeks.
# A pizza week is a pre-order Menu; its pickup days are the nights.
module PizzaKitchen
  module_function

  def menus
    Menu.unscoped.preorder
  end

  # Newest week first
  def menus_newest_first
    menus.order(Arel.sql("LOWER(menus.week_id) DESC"))
  end

  # The week Ezra is working on: the pizza menu with the next pickup day that
  # hasn't ended, else an upcoming one with no days yet (just created), else
  # the newest.
  def default_menu
    Menu.current_preorder ||
      menus.where.missing(:pickup_days)
           .where("LOWER(menus.week_id) >= ?", Time.zone.now.week_id)
           .order(Arel.sql("LOWER(menus.week_id)")).first ||
      menus_newest_first.first
  end

  # The guest chef's logo (Setting.pizza_logo_blob_id), shown in the site
  # header while the Pizza tab is open. PNG keeps a transparent background.
  LOGO_SIZE = { resize_to_limit: [ 800, 400 ], format: :png }.freeze

  def logo_blob
    id = Setting.pizza_logo_blob_id
    ActiveStorage::Blob.find_by(id: id) if id.present?
  end

  # The resized logo's path, or nil when there's none (or it can't be shown)
  def logo_path
    blob = logo_blob
    return unless blob&.representable?

    Rails.application.routes.url_helpers.rails_representation_path(blob.representation(LOGO_SIZE), only_path: true)
  end

  # A new logo replaces the old one, whose file is purged
  def replace_logo!(upload)
    old = logo_blob
    blob = ActiveStorage::Blob.create_and_upload!(io: upload, filename: upload.original_filename,
                                                  content_type: upload.content_type)
    Setting.pizza_logo_blob_id = blob.id
    old&.purge_later
    blob
  end

  def remove_logo!
    old = logo_blob
    Setting.pizza_logo_blob_id = nil
    old&.purge_later
  end

  # The pizza week before this one, to copy from.
  def previous_menu(menu)
    menus_newest_first.where("LOWER(menus.week_id) < ?", menu.week_id.downcase).first
  end

  # :draft until the week's regular menu is emailed (or while it has no
  # nights), :live while any night still takes orders, then :closed.
  def status(menu)
    return :draft if menu.pickup_days.none?
    return :closed if menu.ordering_closed?
    return :draft if menu.not_open_yet?
    :live
  end

  # "Week of Dec 14" (the Monday)
  def week_label(menu)
    "Week of #{(Time.zone.from_week_id(menu.pickup_week_id || menu.week_id) + 1.day).strftime('%b %-d')}"
  end

  # The week id after the newest pizza week (or after this week)
  def next_week_id
    newest = menus_newest_first.first
    after = newest ? Time.zone.from_week_id(newest.week_id) : Time.zone.now - 7.days
    (after + 7.days).week_id
  end

  class CopyError < StandardError; end

  # Copies last week's pizzas, toppings (with their pizzas, limits and
  # periods) and nights (moved into this week, with their pickup times) onto
  # an empty week. Menu#copy_from does the work, as it does for /admin.
  def copy_last_week!(menu)
    previous = previous_menu(menu)
    raise CopyError, "There's no earlier pizza week to copy." unless previous
    if menu.menu_items.exists? || menu.modifiers.exists?
      raise CopyError, "This week already has pizzas or toppings, so there's nothing to copy into."
    end

    menu.transaction do
      menu.copy_from(previous, copy_menu_note: true)
      menu.update!(max_per_order: previous.max_per_order) if menu.max_per_order.nil? && previous.max_per_order
    end
    previous
  end

  # "15 pickup times · room for 30 pies"
  def day_math(day)
    return "No pickup times: set an end time, minutes and pies per time" unless day.slotted?
    times = day.slot_times.size
    "#{times} pickup #{'time'.pluralize(times)} · room for #{times * day.slot_capacity} pies"
  end

  def day_room(day)
    day.slotted? ? day.slot_times.size * day.slot_capacity : nil
  end

  # "6:00p", "6:10p"
  def short_time(time)
    time.strftime("%-l:%M%P").delete_suffix("m")
  end

  # "6:00–8:30p"
  def window(day)
    start = short_time(day.pickup_at)
    return start unless day.pickup_end_at
    finish = short_time(day.pickup_end_at)
    start = start.delete_suffix("p").delete_suffix("a") if start[-1] == finish[-1]
    "#{start}–#{finish}"
  end

  # "Thu 4p"
  def close_label(day)
    "#{day.order_deadline_at.strftime('%a')} #{short_time(day.order_deadline_at).sub(':00', '')}"
  end

  # --- Tonight ---

  # Today's pizza night, else the next one, else the last one.
  def default_day
    days = PickupDay.unscoped.joins(:menu).where(menus: { menu_type: "preorder" })
    days.where("pickup_days.pickup_at >= ?", Time.zone.now.beginning_of_day).order(:pickup_at).first ||
      days.order(pickup_at: :desc).first
  end

  # A week's night for the Orders tab: its next night that hasn't passed,
  # else its last.
  def default_day_in(menu, now = Time.zone.now)
    days = menu.pickup_days
    days.where("pickup_days.pickup_at >= ?", now.beginning_of_day).first || days.last
  end

  # Orders with pies on this night, by pickup time
  def orders_for(day)
    Order.where(menu_id: day.menu_id)
         .where(id: OrderItem.where(pickup_day_id: day.id).select(:order_id))
         .includes(:user, order_items: :item)
         .order(:pickup_slot_at, :id)
         .to_a
  end

  # In the order they were added (order item id), so Tonight and the labels
  # list an order's pies the same way every time.
  def pies_for(order, day)
    order.order_items.select { |oi| oi.pickup_day_id == day.id }.sort_by(&:id)
  end

  def pie_count(order, day)
    pies_for(order, day).sum(&:quantity)
  end

  # status: the time's PickupDay::SlotStatus, nil for the "Other" group
  Slot = Struct.new(:at, :orders, :pies, :status, keyword_init: true)

  # Every pickup time of the night with its orders; orders at a time that
  # isn't one of the night's (or with none) come last with at: nil.
  def slots_for(day, orders)
    by_time = orders.group_by { |order| order.pickup_slot_at&.to_i }
    slots = day.slot_statuses.map do |status|
      at_time = by_time.delete(status.at.to_i) || []
      Slot.new(at: status.at, orders: at_time, pies: at_time.sum { |o| pie_count(o, day) }, status: status)
    end
    others = by_time.values.flatten
    slots << Slot.new(at: nil, orders: others, pies: others.sum { |o| pie_count(o, day) }, status: nil) if others.any?
    slots
  end

  # The first time a walk-in could have `pies` pies: open, with room for all
  # of them, and not started. Once the night is taking orders past its
  # deadline, also at least the menu's cutoff away, as for online orders
  # (PickupDay#bookable_slot?). nil when nothing's left.
  def next_open_time(day, statuses, pies: 1, now: Time.zone.now)
    earliest = day.service_slot_cutoff(now) if day.in_service?(now)
    statuses.find { |slot| slot.remaining >= pies && slot.at > now && (earliest.nil? || slot.at >= earliest) }&.at
  end

  # "about 12 min"
  def wait_label(time, now = Time.zone.now)
    "about #{((time - now) / 60).ceil} min"
  end

  # Places still open to anyone, at times that haven't started
  def open_places(statuses, now = Time.zone.now)
    statuses.select { |slot| slot.at > now }.sum(&:remaining)
  end

  # "Sam P."
  def short_name(user)
    return user.email if user.first_name.blank?
    [ user.first_name, user.last_name.to_s.first ].compact_blank.join(" ") + (user.last_name.present? ? "." : "")
  end

  # --- What to make (prep) ---

  # One night's prep list: pies booked against the room, every pizza on the
  # week with its count (0 too) and switch, every topping with how many pies
  # need it that night and what stock is left. The kitchen's What to make
  # page and the admin dashboard's What to bake grid both read this.
  # walk_ins and open_places: places the kitchen gave to walk-ins, and those
  # still open (closed times aren't), so the most dough the night could need.
  Prep = Struct.new(:day, :menu, :pizzas, :toppings, :pies, :room, :walk_ins, :open_places, keyword_init: true) do
    def most_pies = pies + walk_ins + open_places
  end
  PrepPizza = Struct.new(:menu_item, :name, :count, :available, keyword_init: true)
  PrepTopping = Struct.new(:modifier, :name, :count, :available, :limit, :limit_period, :remaining,
                           keyword_init: true) do
    def limited? = !remaining.nil?

    # "3 per night · 1 left", "10 per week · 5 left" or "no limit"
    def stock_label
      limited? ? "#{limit} per #{limit_period} · #{remaining} left" : "no limit"
    end
  end

  # Prep for several nights at once, a few queries per pizza week however
  # many nights: menu items with their items, toppings, topping counts by
  # night (also what weekly limits count) and pies by night and pizza.
  def prep_for_days(days)
    days = days.to_a
    return [] if days.empty?

    pies_by_day_item = OrderItem.joins(:order, :pickup_day)
                                .where(pickup_day_id: days.map(&:id))
                                .where("orders.menu_id = pickup_days.menu_id")
                                .group(:pickup_day_id, :item_id).sum(:quantity)
    # { day id => that day's PickupDay#slot_counts }
    slot_counts = Hash.new { |counts, day_id| counts[day_id] = {} }
    OrderItem.joins(:order, :pickup_day)
             .where(pickup_day_id: days.map(&:id))
             .where("orders.menu_id = pickup_days.menu_id")
             .where.not(orders: { pickup_slot_at: nil })
             .group(:pickup_day_id, "orders.pickup_slot_at").sum(:quantity)
             .each { |(day_id, at), pies| slot_counts[day_id][at.to_i] = pies }
    ActiveRecord::Associations::Preloader.new(records: days, associations: :slot_holds).call
    menus = Menu.unscoped.where(id: days.map(&:menu_id).uniq).index_by(&:id)
    per_menu = menus.transform_values do |menu|
      { menu_items: menu.sorted_menu_items(includes: :item),
        modifiers: menu.modifiers.to_a,
        topping_counts: Modifier.ordered_counts_by_day(menu) }
    end

    days.map do |day|
      data = per_menu.fetch(day.menu_id)
      pizzas = data[:menu_items].map do |menu_item|
        PrepPizza.new(menu_item: menu_item, name: menu_item.item.name, available: menu_item.available,
                      count: pies_by_day_item.fetch([ day.id, menu_item.item_id ], 0))
      end
      toppings = data[:modifiers].map do |modifier|
        PrepTopping.new(modifier: modifier, name: modifier.name, available: modifier.available,
                        count: data[:topping_counts].fetch([ modifier.id, day.id ], 0),
                        limit: modifier.limit, limit_period: modifier.limit_period,
                        remaining: modifier.remaining(data[:topping_counts], day.id))
      end
      pies = pies_by_day_item.sum { |(day_id, _), n| day_id == day.id ? n : 0 }
      statuses = day.slot_statuses(slot_counts[day.id])
      Prep.new(day: day, menu: menus.fetch(day.menu_id), pizzas: pizzas, toppings: toppings,
               pies: pies, room: day_room(day), walk_ins: statuses.sum(&:walk_ins), open_places: open_places(statuses))
    end
  end

  # The pizza nights of this week (Sunday on) and next week, in order
  def prep_days(now = Time.zone.now)
    start = now.beginning_of_week(:sunday)
    PickupDay.unscoped.joins(:menu).where(menus: { menu_type: "preorder" })
             .where(pickup_at: start...(start + 14.days))
             .order(:pickup_at).to_a
  end

  # --- Labels ---

  # Avery sheets, US letter, in inches: label size, columns x rows, page
  # margins and the distance from one label to the next (pitch).
  SHEETS = {
    "5163" => { name: "Avery 5163", size: "2 × 4 in", per_sheet: 10, width: 4.0, height: 2.0, cols: 2, rows: 5,
                top: 0.5, left: 0.15625, h_pitch: 4.1875, v_pitch: 2.0 },
    "5164" => { name: "Avery 5164", size: "3⅓ × 4 in", per_sheet: 6, width: 4.0, height: 3.3333, cols: 2, rows: 3,
                top: 0.5, left: 0.15625, h_pitch: 4.1875, v_pitch: 3.3333 },
    "5162" => { name: "Avery 5162", size: "1⅓ × 4 in", per_sheet: 14, width: 4.0, height: 1.3333, cols: 2, rows: 7,
                top: 0.8333, left: 0.15625, h_pitch: 4.1875, v_pitch: 1.3333 }
  }.freeze
  DEFAULT_SHEET = "5163".freeze

  Label = Struct.new(:time, :day, :name, :pizza, :toppings, :note, :count, keyword_init: true)

  # One label per pie: an order item with quantity 2 is two labels.
  def labels_for(day)
    orders_for(day).flat_map do |order|
      pies = pies_for(order, day).flat_map { |oi| [ oi ] * oi.quantity }
      pies.each_with_index.map do |oi, i|
        Label.new(
          time: order.pickup_slot_at ? short_time(order.pickup_slot_at) : short_time(day.pickup_at),
          day: day.pickup_at.strftime("%a %-m/%-d"),
          name: short_name(order.user),
          pizza: oi.item.name,
          toppings: oi.modifier_names.present? ? "+ #{oi.modifier_names}" : "No toppings",
          note: order.comments.presence,
          count: "Pie #{i + 1} of #{pies.size}"
        )
      end
    end
  end

  # --- Accounting ---

  # One pizza week's sales and the guest chef's payout. Every line is valued
  # at the prices snapshotted when it was ordered: a line's price is the pie
  # plus its toppings, so a pie's dollars are the line's price less its
  # toppings'. A pie paid with credits counts at its menu price too (Motzi
  # collected that money when the credits were bought); `by_card` and
  # `by_credits` split the sales so both are visible. Motzi keeps cut_percent
  # of the sales and the chef gets the rest. Stripe's fees aren't taken out.
  # Comped orders (on the house) aren't sales: they're counted on their own,
  # at menu prices, and the payout leaves them out. `comps` lists each one:
  # who it was for and who put it on the house.
  Accounting = Struct.new(:menu, :orders, :pies, :pizzas, :toppings, :pizza_total, :topping_total,
                          :sales, :by_card, :by_credits, :credits_spent, :charged,
                          :cut_percent, :cut, :payout, :comp_orders, :comp_pies, :comp_value, :comps,
                          keyword_init: true)
  # One comped order. `by` is who comped it, or nil when a member with free
  # pizza comped their own order.
  AccountingComp = Struct.new(:order, :name, :day, :pies, :value, :by, keyword_init: true)
  # name, count (pies or toppings), each (the price, or nil when it varied), total
  AccountingLine = Struct.new(:name, :count, :each_price, :total, keyword_init: true)

  def accounting(menu)
    all_lines = OrderItem.joins(:order).where(orders: { menu_id: menu.id })
                         .includes(:item, order: [ :user, :comped_by ], order_item_modifiers: :modifier).to_a
    comps, lines = all_lines.partition { |line| line.order.comped? }

    pies = Hash.new { |h, k| h[k] = [] }
    toppings = Hash.new { |h, k| h[k] = [] }
    by_card = by_credits = BigDecimal("0")
    credits_spent = 0
    lines.each do |line|
      topping_each = line.order_item_modifiers.sum(BigDecimal("0"), &:price)
      pies[line.item.name] << [ line.quantity, line.price - topping_each ]
      line.order_item_modifiers.each { |m| toppings[m.modifier.name] << [ line.quantity, m.price ] }

      dollars = line.price * line.quantity
      if line.order.stripe_charge_amount.present?
        by_card += dollars
      else
        by_credits += dollars
        credits_spent += line.credits * line.quantity
      end
    end

    pizza_lines = accounting_lines(pies)
    topping_lines = accounting_lines(toppings)
    sales = (pizza_lines + topping_lines).sum(BigDecimal("0"), &:total)
    cut_percent = (menu.motzi_cut_percent || Setting.pizza_motzi_cut_percent).to_d
    cut = (sales * cut_percent / 100).round(2)

    Accounting.new(
      menu: menu, orders: lines.map(&:order_id).uniq.size, pies: lines.sum(&:quantity),
      pizzas: pizza_lines, toppings: topping_lines,
      pizza_total: pizza_lines.sum(BigDecimal("0"), &:total),
      topping_total: topping_lines.sum(BigDecimal("0"), &:total),
      sales: sales, by_card: by_card, by_credits: by_credits, credits_spent: credits_spent,
      charged: menu.orders.sum(:stripe_charge_amount),
      cut_percent: cut_percent, cut: cut, payout: sales - cut,
      comp_orders: comps.map(&:order_id).uniq.size, comp_pies: comps.sum(&:quantity),
      comp_value: comps.sum(BigDecimal("0")) { |line| line.price * line.quantity },
      comps: accounting_comps(comps)
    )
  end

  def accounting_comps(lines)
    lines.group_by(&:order).map do |order, order_lines|
      comper = order.comped_by
      AccountingComp.new(
        order: order, name: short_name(order.user),
        day: (order.pickup_slot_at || order.pickup_days_with_items.first&.pickup_at)&.strftime("%a %-m/%-d"),
        pies: order_lines.sum(&:quantity),
        value: order_lines.sum(BigDecimal("0")) { |line| line.price * line.quantity },
        by: comper && comper != order.user ? short_name(comper) : nil
      )
    end.sort_by { |comp| [ comp.order.pickup_slot_at || comp.order.created_at, comp.order.id ] }
  end

  # { name => [[quantity, unit price], ...] } → AccountingLines by name
  def accounting_lines(groups)
    groups.sort_by { |name, _| name.downcase }.map do |name, sales|
      prices = sales.map(&:last).uniq
      AccountingLine.new(name: name, count: sales.sum(&:first),
                         each_price: (prices.first if prices.one?),
                         total: sales.sum(BigDecimal("0")) { |quantity, price| quantity * price })
    end
  end

  # The week Accounting opens on: the newest that has started, else the one
  # Ezra is working on.
  def default_accounting_menu(now = Time.zone.now)
    started = PickupDay.unscoped.where("pickup_at < ?", now).select(:menu_id)
    menus_newest_first.where(id: started).first || default_menu
  end

  # The pizza weeks either side of this one, for paging: [earlier, later]
  def neighbors(menu)
    key = menu.week_id.downcase
    [ menus_newest_first.where("LOWER(menus.week_id) < ?", key).first,
      menus.where("LOWER(menus.week_id) > ?", key).order(Arel.sql("LOWER(menus.week_id)")).first ]
  end
end
