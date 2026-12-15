require "test_helper"

class MenuTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  def setup
    menus(:week2).make_current!
  end

  test "items connected to menu through menu_items" do
    week1 = menus(:week1)
    assert_equal "week1", week1.name
    assert_equal 2, week1.items.count
  end

  test "Menu.current" do
    assert_equal menus(:week2), Menu.current
  end

  test "make current" do
    week2 = menus(:week2)
    week2.make_current!
    week2.make_current!
    assert_equal week2.id, Menu.current.id, "ok to call twice on same menu"

    week1 = menus(:week1)
    week1.make_current!
    assert_equal week1.id, Menu.current.id
  end

  test "sending weekly email" do
    week3 = menus(:week3)

    refute week3.current?, "week 2 starts as the current menu"

    refile_menu(week3, Time.zone.now.prev_week_id)
    error = assert_raises(Menu::PublishError) { week3.publish_to_subscribers! }
    assert_match(/current week's menu or future week's menu/, error.message)
    assert_nil week3.reload.emailed_at, "a refused publish isn't recorded as sent"

    refile_menu(week3, Time.zone.now.week_id)
    assert_email_sent(User.receive_weekly_menu.count) do
      num_emails = week3.publish_to_subscribers!
      assert_equal num_emails, User.receive_weekly_menu.count, "sent emails returned"
    end

    assert week3.current?
    assert week3.emailed_at.present?
  end

  test "ordering closed" do
    week3 = menus(:week3)

    travel_to(week3.latest_deadline + 5.minutes) do
      assert week3.ordering_closed?
    end

    travel_to(week3.latest_deadline - 1.hour) do
      refute week3.ordering_closed?
    end
  end

  test "w3_last_deadline" do
    week3 = menus(:week3)

    w3_last_deadline = Time.zone.parse("2019-01-17 10:00 PM")
    assert_equal week3.latest_deadline, w3_last_deadline
    assert_equal week3.pickup_days.maximum(:order_deadline_at), w3_last_deadline
  end

  test "copy_from" do
    week1 = menus(:week1)
    week3 = menus(:week3)

    week3.copy_from(week1)

    assert_equal week1.items.count, week3.items.count, "same number of items"
    assert_equal week1.pickup_days.count, week3.pickup_days.count, "same number of pickup_days"
    assert_equal week1.menu_items.map { |i| i.menu_item_pickup_days.count }.sum,
                 week3.menu_items.map { |i| i.menu_item_pickup_days.count }.sum, "same sum of menu_item_pickup_days"
  end

  test "copy_from skips items already on the menu and appends the rest" do
    week1 = menus(:week1)
    target = Menu.create!(name: "week4", week_id: "19w04")
    target.pickup_days.create!(pickup_at: Time.zone.parse("2019-01-24 15:00"), order_deadline_at: Time.zone.parse("2019-01-22 21:00"))
    mine = target.menu_items.create!(item: items(:classic), subscriber: false, sort_order: 3)

    target.copy_from(week1)

    assert_equal [ items(:classic).id, items(:pumpkin).id ], target.sorted_menu_items.map(&:item_id)
    assert_equal [ 3, 4 ], target.sorted_menu_items.map(&:sort_order), "copied items go after what's there"
    refute mine.reload.subscriber, "the item that was already here keeps its settings"

    assert_no_difference [ "MenuItem.count", "MenuItemPickupDay.count", "PickupDay.count" ] do
      target.copy_from(week1)
    end
  end

  test "sorted_menu_items is stable: sort order, then id" do
    menu = Menu.create!(name: "week4", week_id: "19w04")
    c = menu.menu_items.create!(item: items(:classic))
    b = menu.menu_items.create!(item: items(:rye), sort_order: 2)
    a = menu.menu_items.create!(item: items(:donuts), sort_order: 2)
    d = menu.menu_items.create!(item: items(:pumpkin))
    assert_equal [ b, a, c, d ], menu.reload.sorted_menu_items
  end

  test "copy_from keeps each item's pay what you can setting" do
    week1 = menus(:week1)
    menu_items(:w1_pumpkin).update!(pay_what_you_can: false)
    target = Menu.create!(name: "week4", week_id: "19w04")

    target.copy_from(week1)

    assert_equal({ items(:classic).id => true, items(:pumpkin).id => false },
                 target.menu_items.pluck(:item_id, :pay_what_you_can).to_h)
  end

  test "copy_from keeps each item's limit type and weekly limit, clearing a sold-out one" do
    week1 = menus(:week1)
    menu_items(:w1_classic).update!(limit_type: "week", weekly_limit: 12)
    menu_items(:w1_pumpkin).update!(limit_type: "week", weekly_limit: 0)
    target = Menu.create!(name: "week4", week_id: "19w04")

    target.copy_from(week1)

    assert_equal({ items(:classic).id => [ "week", 12 ], items(:pumpkin).id => [ "week", nil ] },
                 target.menu_items.pluck(:item_id, :limit_type, :weekly_limit).to_h { |id, *rest| [ id, rest ] })
  end

  test "a menu item's limit type is day or week" do
    menu_item = menu_items(:w1_classic)
    assert_equal "day", menu_item.limit_type
    menu_item.limit_type = "month"
    refute menu_item.valid?
  end

  test "copy_from clears sold-out limits" do
    original = menus(:week1)
    target = Menu.create!(name: "week4", week_id: "19w04")

    # Set limits on the original: one positive, one zero (sold out), one nil (unlimited)
    mipds = original.menu_items.flat_map(&:menu_item_pickup_days)
    mipds[0].update!(limit: 5)
    mipds[1].update!(limit: 0)

    target.copy_from(original)

    target_mipds = target.menu_items.flat_map(&:menu_item_pickup_days)
    limits = target_mipds.map(&:limit)

    assert_includes limits, 5, "positive limit carried over"
    refute_includes limits, 0, "sold-out limit (0) should be cleared to nil"
  end

  test "copy_from creates pickup days in target week when missing" do
    original = menus(:week1)
    target = Menu.create!(name: "week4", week_id: "19w04")

    assert_equal 0, target.pickup_days.count

    target.copy_from(original)

    assert_equal original.pickup_days.count, target.pickup_days.count, "pickup days created"

    original_week_start = Time.zone.from_week_id(original.week_id)
    target_week_start = Time.zone.from_week_id(target.week_id)

    original.pickup_days.zip(target.pickup_days).each do |original_day, new_day|
      pickup_offset = original_day.pickup_at - original_week_start
      deadline_offset = original_day.order_deadline_at - original_week_start

      assert_equal target_week_start + pickup_offset, new_day.pickup_at
      assert_equal target_week_start + deadline_offset, new_day.order_deadline_at
    end

    assert_equal original.menu_items.map { |i| i.menu_item_pickup_days.count }.sum,
                 target.menu_items.map { |i| i.menu_item_pickup_days.count }.sum, "same sum of menu_item_pickup_days"
    assert target.menu_items.all? { |mi| mi.menu_item_pickup_days.all? { |mipd| mipd.pickup_day.menu_id == target.id } },
           "menu item pickup days point at target menu pickup days"
  end

  test "copy_from merges pickup days by weekday when target already has some" do
    original = menus(:week1)
    target = Menu.create!(name: "week4", week_id: "19w04")

    original_week_start = Time.zone.from_week_id(original.week_id)
    target_week_start = Time.zone.from_week_id(target.week_id)

    thursday = original.pickup_days.find { |day| day.pickup_at.wday == 4 }
    saturday = original.pickup_days.find { |day| day.pickup_at.wday == 6 }

    target_thursday = target.pickup_days.create!(
      pickup_at: target_week_start + (thursday.pickup_at - original_week_start),
      order_deadline_at: target_week_start + (thursday.order_deadline_at - original_week_start),
    )

    target.copy_from(original)

    target.reload
    target_days = target.pickup_days.index_by { |day| day.pickup_at.wday }

    assert_equal target_thursday.id, target_days[4].id, "existing weekday pickup day reused"
    assert target_days.key?(6), "missing weekday pickup day created"
    assert_equal target.pickup_days.count, 2, "no duplicate weekdays created"
  end

  test "copy_from can copy notes from source menu" do
    original = menus(:week1)
    target = menus(:week3)

    original.update!(
      subscriber_note: "Subscriber note copy",
      menu_note: "Menu note copy",
      day_of_note: "Day of note copy"
    )
    target.update!(
      subscriber_note: "",
      menu_note: nil,
      day_of_note: ""
    )

    target.copy_from(
      original,
      copy_subscriber_note: true,
      copy_menu_note: true,
      copy_day_of_note: true
    )

    target.reload
    assert_equal "Subscriber note copy", target.subscriber_note
    assert_equal "Menu note copy", target.menu_note
    assert_equal "Day of note copy", target.day_of_note
  end

  test "copy_from does not override existing notes" do
    original = menus(:week1)
    target = menus(:week3)

    original.update!(
      subscriber_note: "Subscriber note copy",
      menu_note: "Menu note copy",
      day_of_note: "Day of note copy"
    )
    target.update!(
      subscriber_note: "Existing subscriber note",
      menu_note: "Existing menu note",
      day_of_note: "Existing day of note"
    )

    target.copy_from(
      original,
      copy_subscriber_note: true,
      copy_menu_note: true,
      copy_day_of_note: true
    )

    target.reload
    assert_equal "Existing subscriber note", target.subscriber_note
    assert_equal "Existing menu note", target.menu_note
    assert_equal "Existing day of note", target.day_of_note
  end

  # Holiday menu tests
  test "Menu.current_holiday returns nil when no holiday_menu_id set" do
    Setting.holiday_menu_id = nil
    assert_nil Menu.current_holiday
  end

  test "Menu.current_holiday returns the holiday menu when set" do
    holiday = menus(:passover_2026)
    Setting.holiday_menu_id = holiday.id
    assert_equal holiday, Menu.current_holiday
  ensure
    Setting.holiday_menu_id = nil
  end

  test "Menu.current_holiday returns nil when holiday_menu_id points to missing record" do
    Setting.holiday_menu_id = 999999
    assert_nil Menu.current_holiday
  ensure
    Setting.holiday_menu_id = nil
  end

  test "make_current! for holiday menu sets holiday_menu_id, not menu_id" do
    holiday = menus(:passover_2026)
    original_menu_id = Setting.menu_id
    holiday.make_current!
    assert_equal holiday.id, Setting.holiday_menu_id
    assert_equal original_menu_id, Setting.menu_id, "regular menu_id unchanged"
  ensure
    Setting.holiday_menu_id = nil
  end

  test "make_current! for regular menu does not change holiday_menu_id" do
    Setting.holiday_menu_id = nil
    menus(:week1).make_current!
    assert_nil Setting.holiday_menu_id
  end

  test "current? works correctly for holiday menu" do
    holiday = menus(:passover_2026)
    refute holiday.current?
    Setting.holiday_menu_id = holiday.id
    assert holiday.current?
  ensure
    Setting.holiday_menu_id = nil
  end

  test "current? for regular menu is unaffected by holiday_menu_id" do
    week2 = menus(:week2)
    Setting.holiday_menu_id = menus(:passover_2026).id
    assert week2.current?, "regular menu still current"
  ensure
    Setting.holiday_menu_id = nil
  end

  test "can_publish? for holiday allows months ahead" do
    holiday = menus(:passover_2026)
    travel_to(holiday.earliest_deadline - 60.days)
    assert holiday.can_publish?, "can publish holiday with future deadline"
  end

  test "can_publish? for holiday rejects after all deadlines passed" do
    holiday = menus(:passover_2026)
    travel_to(holiday.latest_deadline + 1.day) do
      refute holiday.can_publish?
    end
  end

  test "can_publish? for holiday returns false when no pickup days" do
    holiday = Menu.create!(name: "Empty Holiday", week_id: "26w20", menu_type: "holiday")
    refute holiday.can_publish?
  end

  test "open_for_orders! makes holiday menu current without sending email" do
    holiday = menus(:passover_2026)
    travel_to(holiday.earliest_deadline - 1.day)
    assert_no_enqueued_jobs do
      holiday.open_for_orders!
    end
    assert_equal holiday.id, Setting.holiday_menu_id
  ensure
    Setting.holiday_menu_id = nil
  end

  test "open_for_orders! rejects regular menus" do
    regular = menus(:week3)
    regular.update!(week_id: Time.zone.now.week_id)
    # Minitest reads extra arguments as exception classes, never as a message
    # pattern, so match the message explicitly.
    error = assert_raises(RuntimeError) { regular.open_for_orders! }
    assert_match(/holiday/, error.message)
  end

  test "open_for_orders! raises when deadline passed" do
    holiday = menus(:passover_2026)
    travel_to(holiday.latest_deadline + 1.day) do
      assert_raises(RuntimeError) { holiday.open_for_orders! }
    end
  end

  test "publish_to_subscribers! still works for regular menu (regression)" do
    week3 = menus(:week3)
    refile_menu(week3, Time.zone.now.week_id)
    assert_email_sent(User.receive_weekly_menu.count) do
      week3.publish_to_subscribers!
    end
    assert week3.current?
  end

  # The "Email to N subscribers" button stays up while the first batch is still
  # going out (recipients are only excluded once their email has been
  # delivered), so a second click used to email everyone again.
  test "publish_to_subscribers! refuses a second send started right after the first" do
    week3 = menus(:week3)
    refile_menu(week3, Time.zone.now.week_id)
    freeze_time

    assert_enqueued_jobs 1, only: SendWeeklyMenuJob do
      week3.publish_to_subscribers!

      travel 2.minutes
      error = assert_raises(Menu::PublishError) { Menu.find(week3.id).publish_to_subscribers! }
      assert_match(/emailed 2 minutes ago/, error.message)
    end
  end

  test "publish_to_subscribers! allows another send once the first has had time to go out" do
    week3 = menus(:week3)
    refile_menu(week3, Time.zone.now.week_id)
    freeze_time

    assert_enqueued_jobs 2, only: SendWeeklyMenuJob do
      week3.publish_to_subscribers!
      travel Menu::RESEND_WAIT + 1.minute
      week3.publish_to_subscribers!
    end
  end

  # Holiday menus are announced in the regular menu's subscriber note; they
  # must never go out as the weekly email.
  test "publish_to_subscribers! refuses holiday menus" do
    holiday = menus(:passover_2026)

    travel_to(holiday.latest_deadline - 1.day) do
      assert holiday.can_publish?
      assert_no_enqueued_jobs only: SendWeeklyMenuJob do
        error = assert_raises(Menu::PublishError) { holiday.publish_to_subscribers! }
        assert_match(/holiday/i, error.message)
      end
    end
    assert_nil holiday.reload.emailed_at
  end

  test "two menus can share week_id with different menu_type" do
    week_id = "26w20"
    regular = Menu.create!(name: "Regular 26w20", week_id: week_id, menu_type: "regular")
    holiday = Menu.create!(name: "Holiday 26w20", week_id: week_id, menu_type: "holiday")
    assert regular.persisted?
    assert holiday.persisted?
  end

  test "menu with a week_id already used by the same menu_type is invalid" do
    week_id = "26w21"
    Menu.create!(name: "Holiday A", week_id: week_id, menu_type: "holiday")
    dup = Menu.new(name: "Holiday B", week_id: week_id, menu_type: "holiday")
    assert_not dup.valid?
    assert_includes dup.errors[:week_id], "has already been taken"
    assert_raises(ActiveRecord::RecordInvalid) { dup.save! }
  end

  test "menu with blank week_id is invalid" do
    menu = Menu.new(name: "No week", week_id: "", menu_type: "regular")
    assert_not menu.valid?
    assert_includes menu.errors[:week_id], "can't be blank"
  end

  test "week_id cannot be changed once the menu has been emailed" do
    menu = menus(:week3)
    menu.update!(emailed_at: 1.day.ago)
    menu.week_id = "19w09"
    assert_not menu.valid?
    assert_includes menu.errors[:week_id], "can't be changed after the menu has been emailed or has orders"
  end

  test "week_id cannot be changed once the menu has orders" do
    menu = menus(:week1) # has orders in fixtures
    menu.week_id = "19w09"
    assert_not menu.valid?
    assert_includes menu.errors[:week_id], "can't be changed after the menu has been emailed or has orders"
  end

  test "week_id can be changed on a draft menu" do
    menu = menus(:week3)
    menu.update!(week_id: "19w09")
    assert_equal "19w09", menu.reload.week_id
  end

  test "a menu with no pickup days is closed for ordering instead of raising" do
    menu = Menu.create!(name: "no days yet", week_id: "19w30")
    assert menu.ordering_closed?
  end

  test "a menu with orders can't be destroyed, even outside the admin" do
    menu = menus(:week2)
    assert menu.orders.any?

    assert_no_difference -> { Menu.unscoped.count } do
      refute menu.destroy
    end
    assert menu.errors[:base].any?
    assert menu.pickup_days.reload.any?, "its days are left alone"
  end

  test "a menu without orders can still be destroyed" do
    menu = Menu.create!(name: "spare", week_id: "19w31")
    menu.pickup_days.create!(pickup_at: 1.week.from_now, order_deadline_at: 5.days.from_now)
    assert menu.destroy
  end

  # Copies a menu's pickup days into a new menu filed under week_id, keeping
  # the real dates, to build a menu whose label is off from its pickups.
  def misfiled_copy_of(menu, week_id)
    Menu.create!(name: "misfiled", week_id: week_id).tap do |misfiled|
      menu.pickup_days.each do |day|
        misfiled.pickup_days.create!(pickup_at: day.pickup_at, order_deadline_at: day.order_deadline_at)
      end
    end
  end

  test "pickup_week_id is the week of the first pickup day" do
    assert_equal "19w03", menus(:week3).pickup_week_id
    assert_nil Menu.create!(name: "blank", week_id: "19w09").pickup_week_id
  end

  test "week_mismatch? when a regular menu is filed under another week than its pickups" do
    refute menus(:week3).week_mismatch?
    refute Menu.create!(name: "blank", week_id: "19w09").week_mismatch?, "no pickup days yet: nothing to compare"
    assert misfiled_copy_of(menus(:week3), "19w04").week_mismatch?
  end

  test "week_mismatch? ignores holiday menus, which are filed by their own rules" do
    holiday = misfiled_copy_of(menus(:week3), "19w07")
    holiday.update!(menu_type: "holiday")
    refute holiday.week_mismatch?
  end

  # 11/8/2026: the 11/12–11/14 menu went out filed under the next week (26w47),
  # and once emailed its week was locked, so 11/19–11/21 had nowhere to go.
  test "publish_to_subscribers! refuses a menu filed under another week than its pickups" do
    week3 = refile_menu(menus(:week3), Time.zone.now.week_id)
    week3.update!(week_id: (Time.zone.now + 1.week).week_id)
    assert week3.can_publish?

    assert_no_enqueued_jobs only: SendWeeklyMenuJob do
      error = assert_raises(Menu::PublishError) { week3.publish_to_subscribers! }
      assert_match(/filed under #{week3.week_id}/, error.message)
      assert_match(/#{Time.zone.now.week_id}/, error.message)
    end
    assert_nil week3.reload.emailed_at
    refute week3.current?
  end

  test "copy_from measures pickup days from the source's real pickup week, not its label" do
    # Pickups in 19w03 but filed under 19w05. Going by labels, a copy into
    # 19w04 would land a week *before* the source; by real dates, a week after.
    original = misfiled_copy_of(menus(:week3), "19w05")
    original.menu_items.create!(item: items(:classic))
    target = Menu.create!(name: "next week", week_id: "19w04")
    target.copy_from(original)

    assert_equal original.pickup_days.order(:pickup_at).map { |d| d.pickup_at + 7.days },
                 target.pickup_days.order(:pickup_at).map(&:pickup_at),
                 "one week after the source's real pickups"
    refute target.reload.week_mismatch?
  end

<<<<<<< HEAD
  test "notes render markdown but strip scripts, handlers and javascript: links" do
    note = "**Fresh** [menu](/menu)\n\n<script>alert(1)</script><img src=x onerror=alert(2)> " \
           "[click](javascript:alert(3)) <iframe src=\"https://evil.example\"></iframe>\n\n" \
           "| a | b |\n|---|---|\n| 1 | 2 |"
    menu = Menu.new(menu_note: note, subscriber_note: note, day_of_note: note)

    [ menu.menu_note_html, menu.subscriber_note_html, menu.day_of_note_html ].each do |html|
      assert html.html_safe?
      assert_includes html, "<strong>Fresh</strong>"
      assert_includes html, %(<a href="/menu">menu</a>)
      assert_includes html, "<td>1</td>"
      assert_not_includes html, "<script"
      assert_not_includes html, "onerror"
      assert_not_includes html, "javascript:"
      assert_not_includes html, "<iframe"
    end
  end

  test "a pizza menu works out its week's bread menu once, and reads it fresh" do
    pizza = menus(:pizza_night)
    bread = email_pizza_week_menu!(emailed_at: nil)
    grouped = /GROUP BY "pickup_days"."menu_id"/

    assert_queries_match(grouped, count: 1) do
      assert pizza.not_open_yet?
      refute pizza.emails_on_its_own?
      assert_match(/Send that menu instead/, pizza.preorder_publish_error)
    end
    assert_equal bread, pizza.weekly_menu

    # the bread menu's emailed_at is read each time, so the pizza opens with it
    bread.update!(emailed_at: Time.zone.parse("2026-12-07 10:00"))
    refute pizza.not_open_yet?

    # reload forgets which menu it was
    bread.destroy!
    assert_queries_match(grouped, count: 1) { assert pizza.reload.emails_on_its_own? }
  end
end
