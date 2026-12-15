class Menu < ApplicationRecord
  # first, so a menu with orders is refused before its days and items go
  has_many :orders, dependent: :restrict_with_error
  has_many :menu_items, dependent: :destroy
  has_many :pickup_days, dependent: :destroy
  has_many :items, through: :menu_items
  has_many :order_items, through: :orders
  has_many :messages, class_name: "Ahoy::Message"
  has_many :modifiers, dependent: :destroy
  has_paper_trail
  default_scope { order("LOWER(week_id) desc") }

  # Explicit attribute needed so older migrations can load Menu before the column exists
  attribute :menu_type, :string, default: "regular"
  # preorder: a guest-chef night like Pizza Mazone (#449). Fixed prices, pickup
  # time slots and toppings; paid by card, or with a member's credits (#489).
  # It opens for orders by itself when the same week's regular menu is emailed
  # (no "make current" step). opens_at is no longer used.
  enum :menu_type, { regular: "regular", holiday: "holiday", preorder: "preorder" }

  validates :week_id, presence: true, uniqueness: { scope: :menu_type }
  validates :max_per_order, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :motzi_cut_percent, numericality: { in: 0..100 }, allow_nil: true
  # Ordering during service (pizza): how long a member may change an order
  # placed then, and how close to a pickup time they may still book it.
  SERVICE_GRACE_MAX = 30
  SERVICE_CUTOFF_MAX = 120
  validates :service_grace_minutes, numericality: { only_integer: true, in: 0..SERVICE_GRACE_MAX,
                                                    message: "must be 0 to #{SERVICE_GRACE_MAX} minutes" }
  validates :service_cutoff_minutes, numericality: { only_integer: true, in: 0..SERVICE_CUTOFF_MAX,
                                                     message: "must be 0 to #{SERVICE_CUTOFF_MAX} minutes" }

  # A new pizza week takes today's cut, and keeps it if the rate changes later
  before_validation(on: :create) do
    self.motzi_cut_percent ||= Setting.pizza_motzi_cut_percent if preorder?
  end
  validate :week_id_unchanged_once_locked, on: :update

  # Once a menu has gone out to subscribers or taken orders it belongs to its week
  # for good. Moving it would drag its orders and pickup days along with it.
  def week_locked?
    persisted? && (emailed_at_in_database.present? || orders.exists?)
  end

  # Menus picked up during a week. week_id is typed in by hand and has been a
  # week off (the 11/12–11/14/2026 menu was filed as 26w47, leaving 26w46
  # looking empty), so when a menu has pickup days, its first one decides which
  # week it belongs to. A menu with no pickup days yet falls back to week_id.
  def self.for_pickup_week(week_id)
    week_start = Time.zone.from_week_id(week_id).beginning_of_day
    picked_up = PickupDay.unscoped.group(:menu_id)
      .having("MIN(pickup_at) >= ? AND MIN(pickup_at) < ?", week_start, week_start + 7.days)
      .pluck(:menu_id)
    undated = unscoped.where(week_id: week_id).where.missing(:pickup_days).pluck(:id)
    where(id: picked_up + undated)
  end

  # Created but never filled in: nothing to order, nobody told, nothing ordered.
  def draft?
    emailed_at.blank? && !current? && menu_items.none? && orders.none?
  end

  def first_pickup_at
    # no query when the days are already loaded (the admin index lists many menus)
    pickup_days.loaded? ? pickup_days.map(&:pickup_at).min : pickup_days.minimum(:pickup_at)
  end

  # The week the menu is actually picked up in, by its first pickup day; nil
  # until it has pickup days.
  def pickup_week_id
    first_pickup_at&.week_id
  end

  # A regular menu filed under a different week than its first pickup day.
  # Holiday menus take orders weeks ahead and aren't held to this.
  def week_mismatch?
    regular? && pickup_week_id.present? && pickup_week_id != week_id
  end

  def week_mismatch_message
    return unless week_mismatch?
    mismatch = "This menu is filed under #{week_id}, but its first pickup day " \
               "(#{first_pickup_at.strftime('%a %-m/%-d')}) is in #{pickup_week_id}."
    if week_locked?
      "#{mismatch} It's been emailed or has orders, so its week can't change now; " \
        "reports go by the pickup days."
    else
      "#{mismatch} Edit the menu and change its week to #{pickup_week_id} before emailing it " \
        "(if another menu holds that week, delete or move that one first). " \
        "Once it's emailed, the week can't be changed."
    end
  end

  def self.current
    Menu.find(Setting.menu_id)
  end

  def self.current_holiday
    return nil unless Setting.holiday_menu_id.present?
    Menu.find(Setting.holiday_menu_id)
  rescue ActiveRecord::RecordNotFound
    nil
  end

  # The pre-order menu /pizza shows: the one with the next pickup day that
  # hasn't ended (today's counts until midnight). Until the week's menu is
  # emailed it shows as opening then (not_open_yet?); after its last
  # deadline, as closed.
  def self.current_preorder
    unscoped.preorder
            .joins(:pickup_days)
            .where("pickup_days.pickup_at >= ?", Time.zone.now.beginning_of_day)
            .group("menus.id")
            .order(Arel.sql("MIN(pickup_days.pickup_at)"))
            .first
  end

  # The regular menu for the week a pre-order menu is picked up in.
  # not_open_yet?, emails_on_its_own? and preorder_publish_error all ask, often
  # several times a page, so which menu it is gets looked up once per instance
  # (until reload); the menu itself is read fresh, so its emailed_at is current.
  def weekly_menu
    @weekly_menu_id = Menu.for_pickup_week(pickup_week_id || week_id).regular.pick(:id) unless defined?(@weekly_menu_id)
    @weekly_menu_id && Menu.find_by(id: @weekly_menu_id)
  end

  def reload(*)
    remove_instance_variable(:@weekly_menu_id) if defined?(@weekly_menu_id)
    super
  end

  # A pre-order menu opens for orders once the same week's regular menu has
  # been emailed (#489), or, in a week with no regular menu, once the pizza
  # menu itself has been emailed; until then it takes none (admins excepted).
  def not_open_yet?
    return false unless preorder?
    return false if emailed_at.present?
    weekly_menu&.emailed_at.blank?
  end

  # A pizza week with no bread menu (a closure, or the baker is away) goes out
  # in its own email instead of riding along in the weekly one.
  def emails_on_its_own?
    preorder? && weekly_menu.nil?
  end

  # Why this pre-order menu can't be emailed to subscribers right now, or nil.
  def preorder_publish_error
    return unless preorder?
    if (bread = weekly_menu)
      "Pizza goes out in #{bread.name}'s email. Send that menu instead."
    elsif !Setting.preorders_public?
      "Turn on pizza for customers first."
    elsif !can_publish?
      if pickup_days.none?
        "Add a pizza night before emailing this menu."
      else
        "Online ordering for this pizza menu has closed."
      end
    end
  end

  # A preorder menu goes live by itself, so there's nothing to make current.
  def make_current!
    raise "Pre-order menus go live by themselves when the week's menu is emailed." if preorder?
    if holiday?
      Setting.holiday_menu_id = self.id
    else
      Setting.menu_id = self.id
    end
  end

  def current?
    if preorder?
      self.id == Menu.current_preorder&.id
    elsif holiday?
      self.id == Setting.holiday_menu_id
    else
      self.id == Setting.menu_id
    end
  end

  def can_publish?
    if holiday? || preorder?
      latest_deadline.present? && Time.zone.now < latest_deadline
    else
      self.week_id >= Time.zone.now.week_id
    end
  end

  # Opens holiday menu for pre-orders — NO EMAIL, intentionally.
  #
  # IMPORTANT: This does NOT send any notification to subscribers.
  # Bakers announce holiday pre-orders in the regular weekly menu's subscriber_note.
  # This is intentional: bakers control the announcement timing themselves.
  #
  # Contrast: publish_to_subscribers! (regular menus) makes current AND sends the weekly email.
  def open_for_orders!
    raise "open_for_orders! is only for holiday menus. Use publish_to_subscribers! for regular menus." unless holiday?
    raise "Cannot open: no pickup days set or all deadlines have passed." unless can_publish?
    make_current!
  end

  def item_counts
    # TODO: how should we represent this?
    day_item_counts = SqlQuery.new(:ordered_items_counts, menu_id: self.id).execute
    # pickup_days = self.pickup_days.all

    {}.tap do |counts|
      day_item_counts.each do |r|
        pickup_day_id = r["pickup_day_id"]
        item_id = r["item_id"]
        num_items = r["sum"]

        if counts[item_id].nil?
          counts[item_id] = {}
        end
        counts[item_id][pickup_day_id] = num_items
      end
    end
  end

  def item_counts_by_pickup_day
    day_item_counts = SqlQuery.new(:ordered_items_counts, menu_id: self.id).execute
    {}.tap do |counts|
      day_item_counts.each do |r|
        pickup_day_id = r["pickup_day_id"]
        item_id = r["item_id"]
        num_items = r["sum"]

        if counts[pickup_day_id].nil?
          counts[pickup_day_id] = {}
        end
        counts[pickup_day_id][item_id] = num_items
      end
    end
  end

  def subscriber_note_html
    @subscriber_note_html ||= Menu.markdown_html(subscriber_note)
  end

  def menu_note_html
    @menu_note_html ||= Menu.markdown_html(menu_note)
  end

  def day_of_note_html
    @day_of_note_html ||= Menu.markdown_html(day_of_note)
  end

  # Raised when publish_to_subscribers! refuses to send; the message is shown
  # to the admin.
  class PublishError < StandardError; end

  # How long after one send before another may start. SendWeeklyMenuJob only
  # skips subscribers whose email has already been delivered, so a second send
  # while the first batch is still going out would email everyone again.
  RESEND_WAIT = 15.minutes

  # Makes a regular menu current and emails it. A pre-order menu is emailed
  # only in a week with no regular menu (emails_on_its_own?); it isn't made
  # current, it opens because its own emailed_at is set (not_open_yet?).
  def publish_to_subscribers!
    if preorder? && (error = preorder_publish_error)
      raise PublishError, error
    end
    if holiday?
      raise PublishError, "Holiday menus aren't emailed to subscribers. Open it for orders and announce it in the regular menu's subscriber note."
    end
    unless can_publish?
      raise PublishError, "can only publish_to_subscribers for current week's menu or future week's menu"
    end
    # Once emailed the week is locked, so a wrong label has to be caught while
    # it can still be fixed.
    raise PublishError, week_mismatch_message if week_mismatch? && !week_locked?

    # Row lock, so two sends started at the same moment can't both get through.
    with_lock do
      if emailed_at.present? && emailed_at > RESEND_WAIT.ago
        ago = ActionController::Base.helpers.time_ago_in_words(emailed_at)
        raise PublishError, "This menu was emailed #{ago} ago and those emails may still be going out. " \
                            "Wait #{RESEND_WAIT.inspect} after a send before sending again."
      end
      self.make_current! unless preorder?
      self.touch :emailed_at # create audit that email was sent
    end

    SendWeeklyMenuJob.users_to_email_count(self).tap do
      # Pass the specific menu ID to the job
      SendWeeklyMenuJob.perform_later(id)
    end
  end

  # The admin comment and activity feed entry for a send, from /admin or
  # /admin/pizza.
  def record_publish!(num_emails, by:)
    notice = "Menu '#{name}' was emailed to #{num_emails} subscribers"
    ActiveAdmin::Comment.create(body: notice, namespace: "admin", resource: self, author: by)
    ActivityEvent.log(
      action: "menu_published",
      week_id: week_id,
      description: notice,
      metadata: { menu_id: id, count: num_emails },
      user: by
    )
    notice
  end

  # A menu with no pickup days has nothing to order for, so it's closed.
  def ordering_closed?
    deadline = latest_deadline
    deadline.nil? || Time.zone.now > deadline
  end

  # A pizza night past its deadline that is still taking orders during
  # service (PickupDay#in_service?)
  def in_service?(now = Time.zone.now)
    preorder? && service_orders? && pickup_days.any? { |day| day.in_service?(now) }
  end

  # Closed to members: every deadline has passed and no night is taking
  # orders during service. Admins aren't held to it.
  def closed_to_members?(now = Time.zone.now)
    return false if latest_deadline.present? && now <= latest_deadline
    !(preorder? && service_orders? && pickup_days.any? { |day| day.taking_orders?(now) })
  end

  SERVICE_SETTINGS = %i[service_orders service_grace_minutes service_cutoff_minutes service_note].freeze

  # "Thursday 12/10, pickup 6:00pm–8:30pm. Order by Thu 12/10 at 4:00pm."
  # Several days are joined: "Thursday 12/10, pickup 6:00pm–8:30pm and
  # Saturday 12/12, pickup 5:00pm–7:00pm." For the weekly menu email, the
  # /menu banner and the /pizza preview card.
  #
  # as_sent: the text of an email that opens ordering itself (a pizza menu
  # in a week with no bread menu), so a test send or preview before it goes
  # out doesn't say orders open later.
  def preorder_summary(as_sent: false)
    days = pickup_days.to_a
    return "" if days.empty?

    text = days.map do |day|
      times = PickupDay.slot_label(day.pickup_at)
      times += "–#{PickupDay.slot_label(day.pickup_end_at)}" if day.pickup_end_at
      "#{day.long_name}, pickup #{times}"
    end.to_sentence + "."
    next_deadline = days.map(&:order_deadline_at).select { |at| at > Time.zone.now }.min
    if not_open_yet? && !as_sent
      text + " Orders open when this week's menu goes out."
    elsif next_deadline
      text + " Order by #{next_deadline.strftime('%a %-m/%-d at %-l:%M%P')}."
    else
      text
    end
  end

  # A pre-order menu picked up in this week (#449), for the weekly menu email
  # and the /menu banner.
  def self.preorder_for_week(week_id)
    for_pickup_week(week_id).preorder.first
  end

  def earliest_deadline
    self.pickup_days.minimum(:order_deadline_at)
  end

  def latest_deadline
    self.pickup_days.maximum(:order_deadline_at)
  end

  def sorted_menu_items(includes: nil)
    my_menu_items = self.menu_items
    if includes.present?
      my_menu_items = my_menu_items.includes(includes)
    end

    # id breaks ties (several items without a sort order, or with the same
    # one), so the order is the same on every load.
    my_menu_items.sort_by { |mi| [ mi.sort_order.nil? ? 1_000 : mi.sort_order, mi.id || 0 ] }
  end

  def copy_from(original_menu, options = {})
    copy_notes_from(original_menu, options)
    # a pizza week keeps last week's ordering-during-service settings
    update!(original_menu.slice(*SERVICE_SETTINGS)) if preorder? && original_menu.preorder?

    pickup_day_map = map_pickup_days_from(original_menu)

    # if there are already items in this menu, append these new ones to the end by offsetting the sort order index
    sort_offset = self.menu_items.pluck(:sort_order).compact.max || 0

    # An item already on this menu stays as it is: copying the same menu twice
    # (or copying into a menu that's partly built) used to add it again.
    already_here = self.menu_items.pluck(:item_id).to_set

    menu_item_map = {}
    to_copy = original_menu.sorted_menu_items.reject { |mi| already_here.include?(mi.item_id) }
    to_copy.each_with_index do |original_mi, index|
      new_mi = self.menu_items.create!(
        item_id: original_mi.item_id,
        subscriber: original_mi.subscriber,
        marketplace: original_mi.marketplace,
        pay_what_you_can: original_mi.pay_what_you_can,
        sort_order: sort_offset + index + 1,
        limit_type: original_mi.limit_type,
        weekly_limit: original_mi.weekly_limit&.positive? ? original_mi.weekly_limit : nil,
      )
      menu_item_map[original_mi.id] = new_mi

      original_mi.menu_item_pickup_days.each do |mipud|
        new_mi.menu_item_pickup_days.create!(
          pickup_day_id: pickup_day_map[mipud.pickup_day_id],
          limit: mipud.limit&.positive? ? mipud.limit : nil,
        )
      end
    end

    copy_modifiers_from(original_menu, menu_item_map)
  end

  # Toppings and which pizza types allow them (#449), with their stock limits
  # (#489). Every topping starts the new week available: an 86 is for a night.
  def copy_modifiers_from(original_menu, menu_item_map)
    original_menu.modifiers.includes(:menu_item_modifiers).each do |original|
      limited = original.limit&.positive?
      modifier = modifiers.create!(
        name: original.name, price: original.price, sort_order: original.sort_order,
        limit: (original.limit if limited), limit_period: (original.limit_period if limited)
      )
      original.menu_item_modifiers.each do |mim|
        new_mi = menu_item_map[mim.menu_item_id]
        modifier.menu_item_modifiers.create!(menu_item: new_mi) if new_mi
      end
    end
  end

  def map_pickup_days_from(original_menu)
    # we intentionally don't support multiple pickup days on the same weekday

    # Measure from the weeks the menus are really picked up in: week_id is typed
    # by hand and has been a week off, which put copied days in the wrong week.
    original_week_start = original_menu.pickup_week_start
    target_week_start = pickup_week_start

    target_days_by_wday = self.pickup_days.index_by { |day| day.pickup_at.wday }

    {}.tap do |map|
      original_menu.pickup_days.each do |pickup_day|
        target_day = target_days_by_wday[pickup_day.pickup_at.wday]
        if target_day.nil?
          target_day = pickup_days.create!(
            pickup_at: target_week_start + (pickup_day.pickup_at - original_week_start),
            order_deadline_at: target_week_start + (pickup_day.order_deadline_at - original_week_start),
            pickup_end_at: pickup_day.pickup_end_at && target_week_start + (pickup_day.pickup_end_at - original_week_start),
            slot_minutes: pickup_day.slot_minutes,
            slot_capacity: pickup_day.slot_capacity,
          )
          target_days_by_wday[pickup_day.pickup_at.wday] = target_day
        end

        map[pickup_day.id] = target_day.id
      end
    end
  end

  def copy_notes_from(original_menu, options)
    attrs = {}

    # for each note, only copy if note is empty in this menu
    if options[:copy_subscriber_note] && subscriber_note.blank?
      attrs[:subscriber_note] = original_menu.subscriber_note
    end
    if options[:copy_menu_note] && menu_note.blank?
      attrs[:menu_note] = original_menu.menu_note
    end
    if options[:copy_day_of_note] && day_of_note.blank?
      attrs[:day_of_note] = original_menu.day_of_note
    end

    update!(attrs) if attrs.any?
  end

  # Start of the week the menu is picked up in (its first pickup day's week,
  # else its week_id), in from_week_id's terms, so pickup offsets line up.
  def pickup_week_start
    Time.zone.from_week_id(pickup_week_id || week_id)
  end

  MARKDOWN = Redcarpet::Markdown.new(Redcarpet::Render::HTML, autolink: true, tables: true)
  MARKDOWN_TAGS = (Rails::HTML5::SafeListSanitizer.allowed_tags.to_a + %w[table thead tbody tr th td]).freeze

  # Staff- and chef-written markdown as HTML that is safe to show. Redcarpet's
  # HTML renderer passes raw tags through, so the output is sanitized: normal
  # formatting (and tables) stays; <script>, <iframe>, on* handlers and
  # javascript: links are stripped.
  # A note saved as binary (ASCII-8BIT) is read as UTF-8, as MarketingCopy.utf8 does.
  def self.markdown_html(text)
    utf8 = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
    ActionController::Base.helpers.sanitize(MARKDOWN.render(utf8), tags: MARKDOWN_TAGS)
  end

  private

  def week_id_unchanged_once_locked
    return unless week_id_changed? && week_locked?
    errors.add(:week_id, "can't be changed after the menu has been emailed or has orders")
  end
end
