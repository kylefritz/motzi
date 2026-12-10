require "test_helper"

# The week picker's week list must agree with Time#week_id and
# Time.zone.from_week_id, since the browser only sees each week's Sunday.
class WeekPickerTest < ActiveSupport::TestCase
  test "every Sunday from 2015 to 2032 round-trips through its week id" do
    sunday = Date.new(2014, 12, 28)
    while sunday < Date.new(2033, 1, 9)
      # any moment in the week has the Sunday's week id
      [ sunday, sunday + 3, sunday + 6 ].each do |day|
        week_id = Time.zone.parse("#{day} 12:00").week_id
        assert_equal sunday, WeekPicker.sunday(week_id), "#{day} is in #{week_id}"
      end
      sunday += 7
    end
  end

  test "week ids are consecutive weeks across New Year" do
    {
      "2026-12-20 10:00" => %w[26w52 26w53 27w01 27w02],
      "2020-12-20 10:00" => %w[20w52 20w53 21w01 21w02],
      "2019-12-15 10:00" => %w[19w51 19w52 20w01 20w02],
      "2027-12-26 10:00" => %w[27w52 28w01 28w02 28w03]
    }.each do |now, expected|
      travel_to Time.zone.parse(now) do
        ids = WeekPicker.week_ids(count: 4)
        assert_equal expected, ids, now
        sundays = ids.map { |w| WeekPicker.sunday(w) }
        assert sundays.all?(&:sunday?), now
        assert_equal [ 7 ], sundays.each_cons(2).map { |a, b| (b - a).to_i }.uniq, now
      end
    end
  end

  test "late Saturday night is still the same week" do
    travel_to Time.zone.parse("2027-01-02 23:30") do
      assert_equal "26w53", WeekPicker.week_ids(count: 1).first
    end
  end

  test "labels" do
    travel_to Time.zone.parse("2026-12-09 10:00") do
      assert_equal "Sun Dec 27 – Sat Jan 2", WeekPicker.range_label("26w53")
      assert_equal "Sun Dec 6 – Sat Dec 12 · 26w50 (this week)", WeekPicker.label("26w50")
      assert_equal "Sun Jan 3 – Sat Jan 9 · 27w01 (has regular)", WeekPicker.label("27w01", note: "has regular")
    end
  end

  test "option carries the Sunday, note, reason and taken types" do
    travel_to Time.zone.parse("2026-12-09 10:00") do
      label, value, html = WeekPicker.option("26w51", note: "pizza week", disabled: true,
                                                      reason: "Already has a pizza week", taken: %w[regular preorder])
      assert_equal "Sun Dec 13 – Sat Dec 19 · 26w51 (pizza week)", label
      assert_equal "26w51", value
      assert_equal true, html[:disabled]
      assert_equal({ sunday: "2026-12-13", note: "pizza week", reason: "Already has a pizza week",
                     taken: "regular,preorder" }, html[:data])

      _, _, plain = WeekPicker.option("26w52")
      assert_equal({ sunday: "2026-12-20" }, plain[:data])
      assert_equal false, plain[:disabled]
    end
  end

  test "select data" do
    travel_to Time.zone.parse("2026-12-09 10:00") do
      assert_equal({ week_picker: true, this_week: "2026-12-06" }, WeekPicker.select_data)
      data = WeekPicker.select_data(type_source: "menu_menu_type")
      assert_equal "menu_menu_type", data[:type_source]
      assert_equal "pre-order", JSON.parse(data[:type_names])["preorder"]
    end
  end
end
