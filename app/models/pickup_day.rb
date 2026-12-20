class PickupDay < ApplicationRecord
  belongs_to :menu
  # Order items are the record of what members ordered and what their credits
  # paid for, so a pickup day that has any can't be deleted (same rule as Item).
  # Declared before the associations so it runs before their dependent: :destroy.
  before_destroy :refuse_destroy_with_order_items
  has_many :order_items
  has_many :menu_item_pickup_days, dependent: :destroy
  # walk-ins and closed times the pizza kitchen set by hand
  has_many :slot_holds, class_name: "PickupSlotHold", dependent: :destroy
  default_scope { order("pickup_at") }
  has_paper_trail

  # Pickup days whose pickup_at falls on this date in the app's time zone
  # (Eastern). pickup_at is stored in UTC, so a plain ::date cast puts an
  # evening pickup on the next day.
  def self.on_date(date)
    where("(pickup_at AT TIME ZONE 'UTC' AT TIME ZONE ?)::date = ?", Time.zone.tzinfo.identifier, date)
  end

  validates :slot_minutes, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :slot_capacity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :slot_settings_complete

  # Pickup time slots (#449): from pickup_at up to (not including)
  # pickup_end_at, every slot_minutes, each holding slot_capacity items.
  # Blank fields mean an ordinary pickup day with no slots.
  def slotted?
    slot_minutes.present? && slot_capacity.present? && pickup_end_at.present?
  end

  def slot_times
    return [] unless slotted?
    times = []
    t = pickup_at
    while t < pickup_end_at
      times << t
      t += slot_minutes.minutes
    end
    times
  end

  # { slot time (epoch seconds) => items ordered for it } across the menu's orders
  def slot_counts
    OrderItem.joins(:order)
             .where(pickup_day_id: id, orders: { menu_id: menu_id })
             .where.not(orders: { pickup_slot_at: nil })
             .group("orders.pickup_slot_at")
             .sum(:quantity)
             .transform_keys(&:to_i)
  end

  # One pickup time: pies ordered for it, places the kitchen gave to walk-ins,
  # and whether the kitchen closed it to online orders.
  SlotStatus = Struct.new(:at, :booked, :walk_ins, :closed, :capacity, keyword_init: true) do
    def taken = booked + walk_ins
    def over = [ taken - capacity, 0 ].max
    def remaining = closed ? 0 : [ capacity - taken, 0 ].max

    # "closed", "1 over", "full" or "2 open", for the kitchen's time menus
    def room_label
      return "closed" if closed
      return "#{over} over" if over.positive?
      remaining.zero? ? "full" : "#{remaining} open"
    end
  end

  # The status of every slot. `counts` is slot_counts, if it's already known.
  def slot_statuses(counts = slot_counts)
    holds = slot_holds.index_by { |hold| hold.slot_at.to_i }
    slot_times.map do |t|
      hold = holds[t.to_i]
      SlotStatus.new(at: t, booked: counts.fetch(t.to_i, 0), walk_ins: hold&.walk_ins || 0,
                     closed: hold&.closed || false, capacity: slot_capacity)
    end
  end

  # [{ at:, remaining: }] for every slot: what customers can still order
  def slots_with_remaining
    slot_statuses.map { |slot| { at: slot.at, remaining: slot.remaining } }
  end

  # The most pies one order may have at `slot`. `own` is how many the order
  # being edited already has there: it may always keep those, even if the
  # time has since filled or closed. Call with this day locked.
  def room_at(slot, own: 0)
    status = slot_statuses.find { |s| s.at.to_i == slot.to_i }
    return own unless status
    free = status.closed ? 0 : status.capacity - (status.taken - own)
    [ free, own ].max
  end

  # The night's slot at this time (a string from a form), or nil
  def slot_at(value)
    at = Time.zone.parse(value.to_s)
    at && slot_times.find { |t| t.to_i == at.to_i }
  rescue ArgumentError
    nil
  end

  # Filling times by hand (the pizza kitchen). Each takes the lock on this row
  # that checkout holds while it counts a slot (OrdersController
  # #enforce_preorder_limits!), so a sale and a fill can't both get the last
  # place.

  # Gives one open place to a walk-in; false if there's none
  def add_walk_in!(slot)
    with_lock do
      next false unless room_at(slot).positive?
      hold_for(slot).tap { |hold| hold.walk_ins += 1 }.save!
    end
  end

  # Gives a walk-in's place back; false if there isn't one
  def remove_walk_in!(slot)
    with_lock do
      hold = hold_for(slot)
      next false unless hold.walk_ins.positive?
      hold.walk_ins -= 1
      hold.save!
    end
  end

  def close_slots!(slots)
    with_lock { slots.each { |slot| hold_for(slot).update!(closed: true) } }
  end

  def open_slots!(slots)
    with_lock { slot_holds.where(slot_at: slots, closed: true).find_each { |hold| hold.update!(closed: false) } }
  end

  # Ordering during service (Ezra's ask): once this night's deadline has
  # passed, while its pizza menu's switch is on and pickup hasn't ended,
  # members may still book a time that starts at least the menu's cutoff from
  # now. Before the deadline nothing changes; with the switch off, the
  # deadline closes the night as it always has.
  def in_service?(now = Time.zone.now)
    menu.preorder? && menu.service_orders? && slotted? &&
      now > order_deadline_at && now < pickup_end_at
  end

  # Whether a member may book `slot` right now. Never a time that has
  # started; before the deadline every other time; during service only one
  # at least service_cutoff_minutes away. `keep` is the time of the order
  # being edited, which it may keep unless it has passed.
  def bookable_slot?(slot, now = Time.zone.now, keep: nil)
    return false if slot <= now
    return true if now <= order_deadline_at
    return false unless in_service?(now)
    return true if keep && keep.to_i == slot.to_i

    slot >= service_slot_cutoff(now)
  end

  # During service, the first time a member may still book
  def service_slot_cutoff(now = Time.zone.now)
    now + menu.service_cutoff_minutes.minutes
  end

  # During service, the moment `slot` stops taking online orders
  def service_closes_at(slot)
    slot - menu.service_cutoff_minutes.minutes
  end

  # Open to members: before the deadline, or in service with a time left
  def taking_orders?(now = Time.zone.now)
    return true if now <= order_deadline_at
    in_service?(now) && slot_times.any? { |t| bookable_slot?(t, now) }
  end

  def self.slot_label(time)
    time.strftime("%-l:%M%P")
  end

  def self.for_pickup_at(dt)
     PickupDay.where("? between pickup_at - interval '8 hours' AND pickup_at + interval '2 hours' ", dt)
  end
  def self.for_order_deadline_at(dt)
    PickupDay.where("? between order_deadline_at - interval '#{Setting.reminder_hours} hours' AND order_deadline_at", dt)
  end

  def day_str
    Date::DAYS_INTO_WEEK.invert[pickup_at.wday].to_s.titleize
  end

  def day_abbr
    I18n.t("date.abbr_day_names")[pickup_at.wday]
  end

  def name
    pickup_at.strftime("%A %m/%d/%y")
  end

  def name_abbr
    pickup_at.strftime("%a %m/%d")
  end

  # e.g. "Tuesday 11/24", for the confirmation email so a holiday pickup
  # can't be mistaken for an ordinary Tuesday.
  def long_name
    pickup_at.strftime("%A %-m/%-d")
  end

  # e.g. "Tuesday 11/24, pickup after 3pm"
  def pickup_summary
    "#{long_name}, pickup after #{pickup_at.strftime("%-l:%M%P").sub(":00", "")}"
  end

  def deadline_data
    {
      pickup_day: pickup_at.strftime("%a"),
      pickup_date: pickup_at.strftime("%b %-d"),
      pickup_time: pickup_at.strftime("%-l:%M %p").gsub(/:00/, "").gsub(/ AM/i, "a").gsub(/ PM/i, "p"),
      deadline_day: order_deadline_at.strftime("%a"),
      deadline_date: order_deadline_at.strftime("%b %-d"),
      deadline_time: order_deadline_at.strftime("%-l:%M %p").gsub(/:00/, "").gsub(/ AM/i, "a").gsub(/ PM/i, "p")
    }
  end

  def deadline_text
    d = deadline_data
    "#{d[:pickup_day]}, #{d[:pickup_date]} pickup after #{d[:pickup_time]} — order by #{d[:deadline_day]}, #{d[:deadline_date]} at #{d[:deadline_time]}"
  end

  private

  def hold_for(slot)
    slot_holds.find_or_initialize_by(slot_at: slot)
  end

  def slot_settings_complete
    fields = [ slot_minutes, slot_capacity, pickup_end_at ]
    return if fields.all?(&:blank?)

    if fields.any?(&:blank?)
      errors.add(:base, "Time slots need all three: pickup end, minutes per slot and items per slot")
    elsif pickup_end_at <= pickup_at
      errors.add(:pickup_end_at, "must be after the pickup time")
    end
  end

  def refuse_destroy_with_order_items
    count = order_items.count
    return if count.zero?

    errors.add(:base, "Can't delete #{name}: #{count} order #{'item'.pluralize(count)} #{count == 1 ? 'is' : 'are'} " \
                      "for this pickup day. Move or remove those orders first.")
    throw :abort
  end
end
