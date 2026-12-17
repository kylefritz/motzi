class Order < ApplicationRecord
  belongs_to :user
  belongs_to :menu
  has_many :order_items, dependent: :destroy
  has_many :items, through: :order_items
  # On the house (pizza comps): nobody paid, and the chef's payout leaves it out
  belongs_to :comped_by, class_name: "User", optional: true
  has_paper_trail ignore: VersionPolicy::ORDER_IGNORE
  visitable :ahoy_visit
  scope :with_comments, -> { where("COALESCE(TRIM(comments), '') <> ''",) }
  # The one definition of a marketplace order vs a credit order: a marketplace
  # order has an amount (0 for a $0 pay-what-you-can order, which has no Stripe
  # charge), a credit order has none. Credit balances use the same test
  # (app/sql_queries/_user_credits.sql.erb, User#credit_ledger).
  scope :marketplace, -> { where("stripe_charge_amount is not NULL") }
  scope :subscriber, -> { where("stripe_charge_amount is NULL") }
  scope :comped, -> { where(comped: true) }
  scope :not_comped, -> { where(comped: false) }
  # Orders that took credits from a balance: credit orders, and card orders
  # that applied credits to some lines (Order#credits_used).
  scope :spent_credits, -> {
    where("stripe_charge_amount is NULL OR EXISTS (SELECT 1 FROM order_items oi " \
          "WHERE oi.order_id = orders.id AND oi.paid_with_credits)")
  }

  # Key for the pg_advisory_xact_lock that serializes order creation per
  # user+menu. Advisory locks are cluster-wide, not per-database, so the
  # database name is part of the key: parallel test workers use separate
  # databases (motzi_test-N) with identical fixtures on one Postgres cluster
  # and would otherwise contend on the same keys (#349). Production has a
  # single database, so this only shifts every key by a constant.
  #
  # crc32 yields 0..2^32-1, which fits the single-bigint lock form without
  # sign conversion. A collision only makes two unrelated order requests wait
  # on each other briefly; it never affects correctness.
  # A pizza order placed during service (PickupDay#in_service?) may be
  # changed or cancelled for the menu's grace period: service_edit_until is
  # set once, when it's placed, so changing the setting later doesn't move
  # it. The kitchen sees it as NEW until someone taps it (kitchen_seen_at).
  before_create :start_service_grace

  def service_order?
    service_edit_until.present?
  end

  def in_service_grace?(now = Time.zone.now)
    service_order? && now <= service_edit_until
  end

  def kitchen_new?
    service_order? && kitchen_seen_at.nil?
  end

  def self.creation_lock_key(user_id:, menu_id:, database: connection.current_database)
    Zlib.crc32("#{database}:order:#{user_id}:#{menu_id}")
  end

  def self.for_menu_id(menu_id)
    self.includes(:user, :items).where(menu_id: menu_id).where("user_id is not null")
  end

  def retail_price
    order_items.map { |oi| oi.price * oi.quantity }.sum
  end

  def credits
    order_items.map { |oi| oi.credits * oi.quantity }.sum
  end

  # Credits this order took from the member's balance. A credit order spends
  # every line's credits; a card order only the lines "Apply credits" paid for
  # (a holiday order paid partly with credits, partly by card). The balance
  # query (_user_credits.sql.erb) counts the same way.
  def credits_used
    return credits if stripe_charge_amount.nil?

    order_items.select(&:paid_with_credits).sum { |oi| oi.credits * oi.quantity }
  end

  # Placed with "Apply credits" (a holiday order): credits paid some lines,
  # or all of them.
  def applied_credits?
    order_items.any?(&:paid_with_credits)
  end

  # A card order that credits paid part of.
  def mixed_payment?
    stripe_charge_amount.present? && applied_credits?
  end

  # How a pizza order was paid for, as the Pizza tab names it: "comp" (on the
  # house), "credits", or "card"
  def paid_with
    return "comp" if comped?

    stripe_charge_amount.nil? ? "credits" : "card"
  end

  # "3 credits", "3 credits + $12.00 on card", "$12.00 on card" or "On the house"
  def payment_summary
    return "On the house" if comped?

    card = "#{ActiveSupport::NumberHelper.number_to_currency(stripe_charge_amount)} on card" if stripe_charge_amount
    credits = "#{credits_used} #{'credit'.pluralize(credits_used)}" if stripe_charge_amount.nil? || mixed_payment?
    [ credits, card ].compact.join(" + ")
  end

  # What the card paid for, at the prices the lines were ordered at.
  def card_retail_price
    order_items.reject(&:paid_with_credits).sum { |oi| oi.price * oi.quantity }
  end

  def items_for_pickup(pickup_day)
    order_items.filter { |oi| oi.pickup_day == pickup_day && !oi.pay_it_forward? }
  end

  # What #update_items! did, for the admin's flash message.
  #   moved      [[item name, PickupDay]] for each line that changed day
  #   unusual    names of moved items the menu doesn't normally offer on their new day
  #   quantities [[item name, new quantity]]
  #   removed    item names
  ItemChanges = Struct.new(:moved, :unusual, :quantities, :removed, keyword_init: true) do
    def any? = [ moved, quantities, removed ].any?(&:present?)
    def moved_day? = moved.present?

    # "Moved Rye to Saturday 12/12. Changed Classic to 2. Removed Seeded.
    # We emailed Dana the new day. Heads up: Rye isn't usually on the menu
    # that day." emailed is who was emailed, or nil.
    def summary(emailed: nil)
      parts = moved.group_by(&:last).map { |day, pairs| "Moved #{pairs.map(&:first).to_sentence} to #{day.long_name}." }
      parts += quantities.map { |name, quantity| "Changed #{name} to #{quantity}." }
      parts << "Removed #{removed.to_sentence}." if removed.any?
      parts << "We emailed #{emailed} the new day." if emailed
      if unusual.any?
        parts << "Heads up: #{unusual.to_sentence} #{unusual.size == 1 ? "isn't" : "aren't"} usually on the menu that day."
      end
      parts.join(" ")
    end
  end

  # Staff edit an order's lines from its admin page (when a member's schedule
  # changes, or they ask for one more loaf). changes maps an order item id to
  # { pickup_day_id:, quantity: }; either key may be left out, and quantity 0
  # removes the line. Like the pizza kitchen's move, it skips the per-day item
  # limits: staff decide. Pizza orders keep their own move (they have pickup
  # times). Quantities only change on credit orders: a card order would need
  # a refund. Everything is checked before anything is saved.
  def update_items!(changes)
    raise ArgumentError, "Pizza orders change from the pizza kitchen" if menu.preorder?

    lines = order_items.includes(:item).index_by(&:id)
    days = menu.pickup_days.index_by(&:id)
    plan = changes.to_h.map do |id, change|
      line = lines[id.to_i] or raise ArgumentError, "That item isn't on this order"
      change = change.to_h.symbolize_keys

      day = line.pickup_day
      if change[:pickup_day_id].present? && !line.pay_it_forward?
        day = days[change[:pickup_day_id].to_i] or raise ArgumentError, "Pick a day on this order's menu"
      end

      quantity = line.quantity
      if change.key?(:quantity)
        quantity = Integer(change[:quantity].to_s, 10, exception: false)
        raise ArgumentError, "#{line.item.name}: quantity must be a whole number from 0 to 99" unless quantity&.between?(0, 99)
        if quantity != line.quantity && stripe_charge_amount
          raise ArgumentError, "This order was paid by card, so its quantities can't change here (it would need a refund)"
        end
      end
      [ line, day, quantity ]
    end

    remaining = lines.size - plan.count { |_line, _day, quantity| quantity.zero? }
    raise ArgumentError, "That would leave the order empty. To cancel it, delete the order." if remaining.zero?

    offered = offered_item_ids_by_day
    result = ItemChanges.new(moved: [], unusual: [], quantities: [], removed: [])
    transaction do
      plan.each do |line, day, quantity|
        name = line.display_name
        if quantity.zero?
          line.destroy!
          result.removed << name
          next
        end

        if day.id != line.pickup_day_id
          result.moved << [ name, day ]
          result.unusual |= [ line.item.name ] unless offered[day.id].include?(line.item_id)
        end
        result.quantities << [ name, quantity ] if quantity != line.quantity
        line.update!(pickup_day: day, quantity: quantity) if line.pickup_day_id != day.id || line.quantity != quantity
      end
    end
    order_items.reset
    result
  end

  # { pickup_day_id => Set of item ids } the menu offers on that day.
  def offered_item_ids_by_day
    MenuItemPickupDay.joins(:menu_item)
                     .where(menu_items: { menu_id: menu_id })
                     .pluck(:pickup_day_id, "menu_items.item_id")
                     .each_with_object(Hash.new { |h, k| h[k] = Set.new }) { |(day_id, item_id), acc| acc[day_id] << item_id }
  end

  # Days this order has something to pick up (pay it forward isn't picked up).
  def pickup_days_with_items
    # Built from the loaded lines (no query when order_items: :pickup_day is
    # preloaded), so a list of orders doesn't run one query per order.
    order_items.map(&:pickup_day).uniq
               .sort_by(&:pickup_at)
               .reject { |pickup_day| items_for_pickup(pickup_day).empty? }
  end

  # "Thu: Classic; 6x Pumpkin". long_days labels each day with its weekday
  # and date instead ("Thursday 1/3: ..."), for the confirmation email.
  def item_list(long_days: false)
    if order_items.empty?
      return "No items"
    end
    StringIO.new.tap do |s|
      prior_day_had_items = false

      pay_it_forwards = order_items.filter { |oi| oi.pay_it_forward? }

      pickup_days_with_items.each do |pickup_day|
        s << "#{prior_day_had_items ? ". " : ""}#{long_days ? pickup_day.long_name : pickup_day.day_abbr}: "

        prior_day_had_items = true

        s << item_counts(pickup_day).map { |name, count| count > 1 ? "#{count}x #{name}" : name }.join("; ")
      end
      unless pay_it_forwards.empty?
        num = pay_it_forwards.map(&:quantity).sum
        unless s.size == 0
          s << ". "
        end
        if num > 1
          s << "#{num}x "
        end
        s << pay_it_forwards.first.item.name
      end
    end.string
  end

  # [["Classic", 1], ["Pumpkin", 6]]: what's picked up that day, the same
  # item (with the same toppings) added up, in natural order.
  def item_counts(pickup_day)
    counts = items_for_pickup(pickup_day).each_with_object(Hash.new(0)) { |oi, acc| acc[oi.display_name] += oi.quantity }
    counts.keys.natural_sort.map { |name| [ name, counts[name] ] }
  end

  def pay_it_forward_count
    order_items.select(&:pay_it_forward?).sum(&:quantity)
  end

  # A pizza night order (a pre-order menu, #449): picked up at its own time,
  # not during the bakery's hours.
  def pizza?
    menu&.preorder? || false
  end

  # "Thursday 12/17 at 6:50pm", for the pizza confirmation's headline and
  # subject. Without a slot, the night's window: "Thursday 12/17, 6:00pm–8:30pm".
  def pizza_pickup_label
    return "#{pickup_slot_at.strftime('%A %-m/%-d')} at #{PickupDay.slot_label(pickup_slot_at)}" if pickup_slot_at

    day = pickup_days_with_items.first
    return if day.nil?

    window = PickupDay.slot_label(day.pickup_at)
    window += "–#{PickupDay.slot_label(day.pickup_end_at)}" if day.pickup_end_at
    "#{day.long_name}, #{window}"
  end

  # "Thursday 12/10, pickup at 6:20pm" for a pre-order with a time slot
  # (#449), else the pickup day's "Thursday 12/10, pickup after 6pm".
  def pickup_summary(pickup_day)
    return pickup_day.pickup_summary unless pickup_slot_at
    "#{pickup_day.long_name}, pickup at #{PickupDay.slot_label(pickup_slot_at)}"
  end

  def pickup_slot_label
    pickup_slot_at && PickupDay.slot_label(pickup_slot_at)
  end

  # Changed after it was placed (#489): an edit replaces the order's items,
  # so they're newer than the order. (updated_at won't do: marking a pizza
  # picked up touches it too.)
  def edited?
    order_items.any? { |oi| oi.created_at > created_at + 1.minute }
  end

  def name
    "Order ##{id}"
  end

  def comments_html
    return if comments.blank?

    # Comments are member-supplied free text shown in the admin panel, so the
    # rendered markdown must be sanitized — Redcarpet's HTML renderer passes raw
    # tags through, and sanitize also strips dangerous schemes (e.g. javascript:)
    # from any links the parser generates.
    ActionController::Base.helpers.sanitize(Menu::MARKDOWN.render(comments))
  end

  private

  def start_service_grace
    return if service_edit_until.present? || !menu&.preorder?

    now = Time.zone.now
    day = order_items.first&.pickup_day
    return unless day&.in_service?(now)

    self.service_edit_until = now + menu.service_grace_minutes.minutes
  end
end
