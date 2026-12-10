# A pizza night as Ezra fills it in (#489): a date, start and end times, when
# online orders close (a time that day or a day or two before), and the
# pickup times' length and pies per time (10 minutes and 2 pies by default).
# It reads from and writes to a PickupDay.
class PizzaKitchen::DayForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  CLOSE_DAYS_BEFORE = { "Same day" => 0, "Day before" => 1, "2 days before" => 2 }.freeze

  attribute :date, :date
  attribute :start_time, :string, default: "18:00"
  attribute :end_time, :string, default: "20:30"
  attribute :close_time, :string, default: "16:00"
  attribute :close_days_before, :integer, default: 0
  attribute :slot_minutes, :integer, default: 10
  attribute :slot_capacity, :integer, default: 2

  validates :date, presence: { message: "is needed" }
  validates :start_time, :end_time, :close_time, format: { with: /\A\d{1,2}:\d{2}\z/, message: "is needed" }
  validates :close_days_before, inclusion: { in: CLOSE_DAYS_BEFORE.values }
  validates :slot_minutes, :slot_capacity, numericality: { only_integer: true, greater_than: 0 }

  def self.from_day(day)
    deadline_days = (day.pickup_at.to_date - day.order_deadline_at.to_date).to_i
    new(
      date: day.pickup_at.to_date,
      start_time: day.pickup_at.strftime("%H:%M"),
      end_time: day.pickup_end_at&.strftime("%H:%M"),
      close_time: day.order_deadline_at.strftime("%H:%M"),
      close_days_before: deadline_days.clamp(0, 2),
      slot_minutes: day.slot_minutes || 10,
      slot_capacity: day.slot_capacity || 2
    )
  end

  # A new night defaults to the week's Thursday
  def self.for_new(menu)
    thursday = (Time.zone.from_week_id(menu.pickup_week_id || menu.week_id) + 4.days).to_date
    last = menu.pickup_days.last
    return new(date: thursday) unless last

    from_day(last).tap { |form| form.date = last.pickup_at.to_date + 2.days }
  end

  # Fills in the pickup day and saves it; false with errors if it doesn't add up.
  def save(day)
    return false unless valid?

    pickup_at = at(date, start_time)
    pickup_end_at = at(date, end_time)
    order_deadline_at = at(date - close_days_before.days, close_time)
    if pickup_end_at <= pickup_at
      errors.add(:end_time, "must be after the start")
      return false
    end
    if order_deadline_at > pickup_end_at
      errors.add(:close_time, "must be before pickup ends")
      return false
    end

    day.assign_attributes(pickup_at: pickup_at, pickup_end_at: pickup_end_at, order_deadline_at: order_deadline_at,
                          slot_minutes: slot_minutes, slot_capacity: slot_capacity)
    return true if day.save

    day.errors.each { |error| errors.add(:base, error.full_message) }
    false
  end

  private

  def at(on, time)
    Time.zone.parse("#{on.iso8601} #{time}")
  end
end
