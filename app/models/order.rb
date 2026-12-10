class Order < ApplicationRecord
  belongs_to :user
  belongs_to :menu
  has_many :order_items, dependent: :destroy
  has_many :items, through: :order_items
  has_paper_trail ignore: VersionPolicy::ORDER_IGNORE
  visitable :ahoy_visit
  scope :with_comments, -> { where("COALESCE(TRIM(comments), '') <> ''",) }
  # The one definition of a marketplace order vs a credit order: a marketplace
  # order has an amount (0 for a $0 pay-what-you-can order, which has no Stripe
  # charge), a credit order has none. Credit balances use the same test
  # (app/sql_queries/_user_credits.sql.erb, User#credit_ledger).
  scope :marketplace, -> { where("stripe_charge_amount is not NULL") }
  scope :subscriber, -> { where("stripe_charge_amount is NULL") }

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
  def self.creation_lock_key(user_id:, menu_id:, database: connection.current_database)
    Zlib.crc32("#{database}:order:#{user_id}:#{menu_id}")
  end

  def self.for_current_menu
    self.for_menu_id(Menu.current.id)
  end

  def self.for_holiday_menu
    holiday_menu = Menu.current_holiday
    return none unless holiday_menu
    self.for_menu_id(holiday_menu.id)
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

  def items_for_pickup(pickup_day)
    order_items.filter { |oi| oi.pickup_day == pickup_day && !oi.pay_it_forward? }
  end

  # Staff move what a member picks up on one day of the menu to another, when
  # their schedule changes. Like the pizza kitchen's move, it skips the
  # per-day item limits: staff decide. Pizza orders keep their own move (they
  # have pickup times). Returns the names of moved items the menu doesn't
  # normally offer on the new day, so staff can double-check with the bakers.
  def move_pickup_day!(from:, to:)
    raise ArgumentError, "Pizza orders move from the pizza kitchen" if menu.preorder?
    raise ArgumentError, "#{to.name} isn't on this order's menu" unless to.menu_id == menu_id

    moving = order_items.select { |oi| oi.pickup_day_id == from.id && !oi.pay_it_forward? }
    raise ArgumentError, "Nothing to pick up on #{from.name}" if moving.empty?

    offered = MenuItemPickupDay.joins(:menu_item)
                               .where(pickup_day_id: to.id, menu_items: { menu_id: menu_id })
                               .pluck("menu_items.item_id").to_set
    transaction do
      moving.each { |oi| oi.update!(pickup_day: to) }
    end
    moving.reject { |oi| offered.include?(oi.item_id) }.map { |oi| oi.item.name }.uniq
  end

  # Days this order has something to pick up (pay it forward isn't picked up).
  def pickup_days_with_items
    PickupDay.where(id: order_items.map(&:pickup_day_id).uniq)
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
        day_items = items_for_pickup(pickup_day)

        s << "#{prior_day_had_items ? ". " : ""}#{long_days ? pickup_day.long_name : pickup_day.day_abbr}: "

        prior_day_had_items = true

        counts = Hash.new(0).tap do |counts|
          day_items.each do |oi|
            counts[oi.display_name] += oi.quantity
          end
        end
        day_item_names = counts.keys.natural_sort
        day_item_names.each_with_index do |name, i|
          if (count = counts[name]) > 1
            s << "#{count}x "
          end

          is_last = i+1 == day_item_names.size

          s << "#{name}#{is_last ? "" : "; "}"
        end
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
end
