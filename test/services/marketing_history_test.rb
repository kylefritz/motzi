require "test_helper"

class MarketingHistoryTest < ActiveSupport::TestCase
  def teardown
    Setting.marketing_copy = {}
  end

  test "a save of the words can be put back" do
    PaperTrail.request(whodunnit: users(:russell).id.to_s) do
      Setting.marketing_copy = { "banner_hours" => "Closed the 24th" }
      Setting.marketing_copy = { "banner_hours" => "Closed the 24th", "home_title" => "Neighborhood Bakery" }
    end
    newest = MarketingHistory.entries.first
    assert_equal "Russell", newest.who
    assert_equal "Words: Home: Big title", newest.what

    MarketingHistory.restore!(newest.id)
    assert_equal({ "banner_hours" => "Closed the 24th" }, Setting.marketing_copy)

    oldest = MarketingHistory.entries.last
    MarketingHistory.restore!(oldest.id)
    assert_equal({}, Setting.marketing_copy)
    assert_equal "Community Bakery", MarketingCopy.text(:home_title)
  end

  test "a page's sections and hiding can be put back" do
    page = MarketingPage.for("about")
    page.layout = page.default_sections.reverse
    page.save!
    page.update!(hidden: true)

    hid, started = MarketingHistory.entries.first(2)
    assert_equal "“Our Process”: hid it", hid.what
    assert_equal "Started changing “Our Process”", started.what

    MarketingHistory.restore!(hid.id)
    assert_not page.reload.hidden?
    assert_equal "about_motzi", page.layout.first["key"]

    MarketingHistory.restore!(started.id)
    assert_nil page.reload.sections
    assert_equal "about_hero", page.layout.first["key"]
  end

  test "undoing the save that added a page hides it; it isn't deleted" do
    page = MarketingPage.create!(title: "Holiday Hours", slug: "holiday-hours", show_in_nav: true)
    MarketingHistory.restore!(MarketingHistory.entries.first.id)
    assert page.reload.hidden?
  end

  test "only marketing saves can be put back" do
    other = PaperTrail::Version.where.not(item_type: "MarketingPage").first ||
            PaperTrail.request(enabled: true) { users(:ljf).update!(first_name: "Laurel") && users(:ljf).versions.last }
    assert_raises(ActiveRecord::RecordNotFound) { MarketingHistory.restore!(other.id) }
  end
end
