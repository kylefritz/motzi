require "test_helper"

class MarketingHelperTest < ActionView::TestCase
  include MarketingHelper

  test "holiday_menu_link returns nil when no current holiday" do
    Setting.holiday_menu_id = nil
    assert_nil holiday_menu_link
  end

  test "holiday_menu_link returns a link while ordering is open" do
    holiday = menus(:passover_2026)
    Setting.holiday_menu_id = holiday.id

    travel_to Time.zone.parse("2026-09-01 10:00") do
      link = holiday_menu_link
      assert_not_nil link
      assert_match holiday.name, link
      # the holiday tab of /menu, so Weekly is a tap away
      assert_match %(href="/menu#passover-specials-2026"), link
    end
  ensure
    Setting.holiday_menu_id = nil
  end

  test "holiday_menu_link returns nil once all ordering deadlines have passed" do
    holiday = menus(:passover_2026)
    Setting.holiday_menu_id = holiday.id

    travel_to Time.zone.parse("2026-10-01 10:00") do
      assert_nil holiday_menu_link
    end
  ensure
    Setting.holiday_menu_id = nil
  end

  test "holiday_menu_link returns nil when the holiday menu has no pickup days" do
    holiday = Menu.create!(name: "Rosh Hashanah Pre-orders", week_id: "26w36", menu_type: "holiday")
    Setting.holiday_menu_id = holiday.id

    assert_nil holiday_menu_link
  ensure
    Setting.holiday_menu_id = nil
    holiday&.destroy
  end

  test "pizza_menu_link links to the Pizza tab while the pizza night takes orders" do
    with_preorders_public do
      email_pizza_week_menu!
      travel_to Time.zone.parse("2026-12-09 10:00") do
        link = pizza_menu_link
        assert_match "Pizza Orders", link
        assert_match %(href="/menu#pizza"), link
      end
    end
  end

  test "pizza_menu_link is nil before the week's menu email opens it" do
    with_preorders_public do
      travel_to Time.zone.parse("2026-12-09 10:00") do
        assert_nil pizza_menu_link
      end
    end
  end

  test "pizza_menu_link is nil once the pizza night is closed" do
    with_preorders_public do
      email_pizza_week_menu!
      travel_to Time.zone.parse("2026-12-11 10:00") do
        assert_nil pizza_menu_link
      end
    end
  end

  test "pizza_menu_link is nil before launch" do
    Setting.preorders_public = false
    email_pizza_week_menu!
    travel_to Time.zone.parse("2026-12-09 10:00") do
      assert_nil pizza_menu_link
    end
  end

  test "subscription_option derives copy from the bundle" do
    weekly = credit_bundles(:mo6_weekly)
    assert_equal "$169 for 26 credits ($6.50 per loaf). This is one loaf of bread every week for six months.",
                 strip_tags(subscription_option(weekly))

    biweekly = credit_bundles(:"mo6_bi-weekly")
    assert_equal "$91 for 13 credits ($7.00 per loaf). This is one loaf of bread every other week for six months.",
                 strip_tags(subscription_option(biweekly))

    three_month = credit_bundles(:mo3_weekly)
    assert_equal "$91 for 13 credits ($7.00 per loaf). This is one loaf of bread every week for three months.",
                 strip_tags(subscription_option(three_month))
  end

  test "count_in_words spells one to twelve and leaves other numbers as digits" do
    assert_equal "one", count_in_words(1)
    assert_equal "twelve", count_in_words(12)
    assert_equal "0", count_in_words(0)
    assert_equal "13", count_in_words(13)
  end

  test "subscription_option doesn't divide by zero for a bundle saved before the checks" do
    bundle = CreditBundle.new(credits: 0, price: 10, breads_per_week: 0)
    assert_equal "$10 for 0 credits", strip_tags(subscription_option(bundle))
    bundle = CreditBundle.new(credits: 10, price: 10, breads_per_week: 0)
    assert_equal "$10 for 10 credits", strip_tags(subscription_option(bundle))
  end

  private

  def with_preorders_public
    Setting.preorders_public = true
    yield
  ensure
    Setting.preorders_public = false
  end
end
