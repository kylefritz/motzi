# Moving a member's pickup to the next day (#608). A member or two a week
# asks to come a day later; staff tap "Move to <day>" on the pickup list and
# the member's items for that date move to the next pickup day of each
# item's menu, so they show up on the next day's list. There's nothing to
# move to on a menu's last pickup day of the week, and pizza orders (pickup
# times) move from the pizza kitchen, so neither offers the move.
class PickupMove
  class Error < StandardError; end

  # The pickup day after this one on its menu (a later date), or nil: the
  # menu's last day of the week, or a pizza night.
  def self.next_day(pickup_day)
    menu = pickup_day.menu
    return nil if menu.preorder? || pickup_day.slotted?

    date = pickup_day.pickup_at.to_date
    menu.pickup_days.find { |pd| pd.pickup_at.to_date > date }
  end

  # "Thu 12/18", or "the next day" when items go to different dates.
  def self.label(days)
    dates = days.map { |pd| pd.pickup_at.to_date }.uniq
    dates.one? ? dates.first.strftime("%a %-m/%-d") : "the next day"
  end

  # The member's own link from the pickup reminder email (#608): "Can't make
  # it today?" A signed token names the member and the date, and stops
  # working when that date is over. It only opens a page that asks first, so
  # a mail scanner following the link moves nothing.
  TOKEN_PURPOSE = :pickup_move

  def self.verifier
    Rails.application.message_verifier(TOKEN_PURPOSE)
  end

  def self.token_for(user, pickup_day)
    date = pickup_day.pickup_at.to_date
    verifier.generate({ "u" => user.id, "d" => date.iso8601 },
                      purpose: TOKEN_PURPOSE, expires_at: date.in_time_zone.end_of_day)
  end

  # The PickupMove a token names, or nil when it's bad or expired.
  def self.from_token(token)
    data = verifier.verified(token.to_s, purpose: TOKEN_PURPOSE)
    return nil unless data.is_a?(Hash)

    user = User.find_by(id: data["u"])
    user && new(user: user, date: Date.iso8601(data["d"]))
  rescue ArgumentError, Date::Error
    nil
  end

  attr_reader :user, :date

  def initialize(user:, date:)
    @user = user
    @date = date.to_date
  end

  # The member's order items picking up on this date.
  def order_items
    @order_items ||= OrderItem.joins(:order)
                              .where(orders: { user_id: user.id })
                              .where(pickup_day_id: PickupDay.unscoped.on_date(date).select(:id))
                              .includes(:item, :order, pickup_day: :menu)
                              .to_a
  end

  # { pickup day => the day its items move to (nil when there's none) }
  def targets
    @targets ||= order_items.map(&:pickup_day).uniq.to_h { |pd| [ pd, self.class.next_day(pd) ] }
  end

  # Every item has a later day on its menu, and none is a pizza order.
  def possible?
    order_items.any? && targets.values.all?
  end

  def label
    self.class.label(targets.values.compact)
  end

  # Moves everything, all or nothing. Returns the names of items the menu
  # doesn't offer on the new day (they still move: staff decide, as on the
  # order page).
  def move!
    raise Error, "#{user.name} has nothing to move from #{date.strftime('%a %-m/%-d')}" unless possible?

    unusual = []
    ApplicationRecord.transaction do
      order_items.group_by(&:order).each do |order, lines|
        changes = lines.to_h { |oi| [ oi.id, { pickup_day_id: targets[oi.pickup_day].id } ] }
        unusual |= order.update_items!(changes).unusual
      end
    end
    unusual
  end
end
