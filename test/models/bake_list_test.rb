require "test_helper"

class BakeListTest < ActiveSupport::TestCase
  def setup
    @weekly = Menu.create!(name: "Weekly", week_id: "31w49")
    @thu = @weekly.pickup_days.create!(pickup_at: Time.zone.parse("2031-12-04 15:00"),
                                       order_deadline_at: Time.zone.parse("2031-12-03 21:00"))
    @sat = @weekly.pickup_days.create!(pickup_at: Time.zone.parse("2031-12-06 10:00"),
                                       order_deadline_at: Time.zone.parse("2031-12-05 21:00"))
    # Menu order is the reverse of alphabetical
    { rye: 0, pumpkin: 1, classic: 2 }.each do |item, position|
      @weekly.menu_items.create!(item: items(item), sort_order: position)
    end
  end

  def order!(menu, lines)
    order = menu.orders.create!(user: users(:jess))
    lines.each { |item, day, qty| order.order_items.create!(item: items(item), pickup_day: day, quantity: qty) }
  end

  def names(day) = day.rows.map(&:name)

  test "items come in the menu's order, with Pay It Forward last" do
    order!(@weekly, [ [ :pay_it_forward, @thu, 2 ], [ :classic, @thu, 1 ], [ :pumpkin, @thu, 3 ], [ :rye, @thu, 1 ] ])

    thu, sat = BakeList.for([ @weekly ])
    assert_equal [ "Rye Five Ways", "Pumpkin", "Classic", "Pay it forward" ], names(thu)
    assert_equal [ 1, 3, 1, 2 ], thu.rows.map(&:quantity)
    assert_equal 7, thu.total
    assert_equal [], sat.rows, "a date with no orders still gets its card"
  end

  test "dates are chronological across menus" do
    holiday = Menu.create!(name: "Holiday", week_id: "31w50", menu_type: :holiday)
    holiday.pickup_days.create!(pickup_at: Time.zone.parse("2031-12-11 15:00"), order_deadline_at: Time.zone.parse("2031-12-09 21:00"))

    dates = BakeList.for([ holiday, @weekly ]).map(&:date)
    assert_equal [ Date.new(2031, 12, 4), Date.new(2031, 12, 6), Date.new(2031, 12, 11) ], dates
  end

  test "on a shared date the weekly menu's items come before the holiday menu's, summed" do
    holiday = Menu.create!(name: "Holiday", week_id: "31w49", menu_type: :holiday)
    holiday_thu = holiday.pickup_days.create!(pickup_at: Time.zone.parse("2031-12-04 16:00"),
                                              order_deadline_at: Time.zone.parse("2031-12-02 21:00"))
    holiday.menu_items.create!(item: items(:almond_cake), sort_order: 0)
    holiday.menu_items.create!(item: items(:classic), sort_order: 1)

    order!(@weekly, [ [ :classic, @thu, 1 ] ])
    order!(holiday, [ [ :classic, holiday_thu, 2 ], [ :almond_cake, holiday_thu, 1 ] ])

    thu = BakeList.for([ @weekly, holiday ]).first
    assert_equal [ "Classic", "Almond Cake" ], names(thu), "Classic keeps its weekly spot"
    assert_equal [ 3, 1 ], thu.rows.map(&:quantity)
    assert thu.holiday?
    assert_not thu.holiday_only?
  end

  test "items ordered but no longer on the menu go after the menu's, by name; ties by name" do
    @weekly.menu_items.find_by(item: items(:pumpkin)).update!(sort_order: 0) # ties with rye
    @weekly.menu_items.find_by(item: items(:classic)).destroy!
    order!(@weekly, [ [ :classic, @thu, 1 ], [ :rye, @thu, 1 ], [ :pumpkin, @thu, 1 ] ])

    assert_equal [ "Pumpkin", "Rye Five Ways", "Classic" ], names(BakeList.for([ @weekly ]).first)
  end
end
