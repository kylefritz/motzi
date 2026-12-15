require "test_helper"

class MarketingPageTest < ActiveSupport::TestCase
  test "a built-in page nobody changed has its original sections and no row" do
    page = MarketingPage.for("about")
    assert page.new_record?
    assert page.built_in?
    assert_equal "/about", page.path
    assert_equal %w[about_hero about_sourcing about_milling about_fermentation about_motzi], page.layout.pluck("key")
    assert page.show_in_nav?
    assert_not MarketingPage.for("home").show_in_nav?
    assert_nil MarketingPage.for("nope")
  end

  test "every built-in section has a partial" do
    MarketingPage::BUILT_IN.each_value do |info|
      info[:sections].each do |key|
        assert Rails.root.join("app/views/marketing_sections/builtin/_#{key}.html.erb").exist?, key
      end
    end
  end

  test "layout= keeps only what a section can have" do
    page = MarketingPage.for("home")
    page.layout = [
      { "type" => "builtin", "key" => "home_hero", "id" => "whatever" },
      { "type" => "builtin", "key" => "about_hero" },                       # another page's
      { "type" => "text", "id" => "s1", "heading" => "  Hi\nthere ", "body" => "One\r\n\r\nTwo", "onclick" => "x" },
      { "type" => "photo", "id" => "BAD ID", "heading" => "", "body" => "", "side" => "sideways" },
      { "type" => "button", "id" => "b1", "label" => "", "url" => "javascript:alert(1)" },
      { "type" => "button", "id" => "b2", "label" => "Order", "url" => "//evil.example" },
      { "type" => "iframe", "src" => "https://example.com" }
    ]
    hero, text, photo, b1, b2 = page.sections
    assert_equal 5, page.sections.size
    assert_equal({ "id" => "home_hero", "type" => "builtin", "key" => "home_hero" }, hero)
    assert_equal({ "id" => "s1", "type" => "text", "heading" => "Hi there", "body" => "One\n\nTwo" }, text)
    assert_match(/\As\h{10}\z/, photo["id"])
    assert_equal "right", photo["side"]
    assert_equal({ "id" => "b1", "type" => "button", "label" => "Learn more", "url" => "/" }, b1)
    assert_equal "/", b2["url"]
  end

  test "a built-in page put back in its original order stores nothing" do
    page = MarketingPage.for("contact")
    page.layout = page.default_sections.reverse
    assert_equal %w[contact_form contact_details contact_hero], page.sections.pluck("key")
    page.layout = page.default_sections
    assert_nil page.sections
  end

  test "the contact form is locked: left out of a layout, it goes back at the end" do
    page = MarketingPage.for("contact")
    page.layout = [ { "type" => "builtin", "key" => "contact_details" }, { "type" => "text", "id" => "t1", "heading" => "Hi", "body" => "" } ]
    assert_equal %w[contact_details t1 contact_form], page.sections.pluck("id")
    # other pages have nothing locked
    about = MarketingPage.for("about")
    about.layout = []
    assert_equal [], about.sections
  end

  # production 500'd on 2026-12-10 when a binary string reached the marketing copy
  test "binary strings are stored as UTF-8" do
    page = MarketingPage.new(slug: "cafe", title: "Caf\xC3\xA9 \xFF".b)
    page.layout = [
      { "type".b => "text".b, "id" => "t1".b, "heading" => "Caf\xC3\xA9 \xFF".b, "body" => "Pain \xC3\xA0 l'ancienne \xFF".b },
      { "type" => "button".b, "id" => "b1", "label" => "Caf\xC3\xA9".b, "url" => "/caf\xC3\xA9".b },
      { "type" => "photo", "id" => "p1", "heading" => "", "body" => "", "image" => "abc\xFF".b, "alt" => "Caf\xC3\xA9".b }
    ]
    page.save!
    page.reload
    strings = [ page.title, *page.sections.flat_map(&:values) ].grep(String)
    strings.each do |value|
      assert_equal Encoding::UTF_8, value.encoding
      assert value.valid_encoding?, value.inspect
    end
    assert_equal "Café \uFFFD", page.title
    assert_equal "Café \uFFFD", page.sections.first["heading"]
    assert_equal "Pain à l'ancienne \uFFFD", page.sections.first["body"]
    assert_equal "/café", page.sections.second["url"]

    contact = MarketingPage.for("contact")
    contact.layout = [ { "type" => "builtin".b, "key" => "contact_form".b }, { "type" => "builtin", "key" => "contact_hero".b } ]
    assert(contact.sections.flat_map(&:values).all? { |v| v.encoding == Encoding::UTF_8 })
  end

  test "a new page needs a free, simple address" do
    assert MarketingPage.new(title: "Holiday Hours", slug: "holiday-hours").valid?
    %w[menu admin users pizza up change_requests Holiday holiday_hours a/b].each do |slug|
      assert_not MarketingPage.new(title: "X", slug: slug).valid?, slug
    end
    MarketingPage.create!(title: "Holiday Hours", slug: "holiday-hours")
    assert_not MarketingPage.new(title: "Again", slug: "holiday-hours").valid?
  end

  test "the home page can't be hidden" do
    home = MarketingPage.for("home")
    home.hidden = true
    assert_not home.valid?
  end

  test "nav and footer: built-in pages that aren't hidden, then added pages that asked" do
    assert_equal %w[about subscribe contact], MarketingPage.in_nav.map(&:slug)
    MarketingPage.create!(title: "Holiday Hours", slug: "holiday-hours", show_in_nav: true)
    MarketingPage.create!(title: "Wholesale", slug: "wholesale", show_in_footer: true)
    MarketingPage.create!(title: "Secret", slug: "secret", show_in_nav: true, hidden: true)
    MarketingPage.for("subscribe").update!(hidden: true)
    assert_equal %w[about contact holiday-hours], MarketingPage.in_nav.map(&:slug)
    assert_equal %w[about contact wholesale], MarketingPage.in_footer.map(&:slug)
  end

  test "a section's photo must be one of the page's own" do
    page = MarketingPage.create!(title: "Holiday Hours", slug: "holiday-hours")
    mine = ActiveStorage::Blob.create_and_upload!(io: file_fixture("pizza.jpg").open, filename: "p.jpg", content_type: "image/jpeg")
    other = ActiveStorage::Blob.create_and_upload!(io: file_fixture("pizza.jpg").open, filename: "o.jpg", content_type: "image/jpeg")
    page.photos.attach(mine)
    assert_equal mine, page.photo_for("image" => mine.signed_id)
    assert_nil page.photo_for("image" => other.signed_id)
    assert_nil page.photo_for("image" => "garbage")
    assert_nil page.photo_for({})
  end

  test "a page with several photos reads its attachments once, not every blob per section" do
    page = MarketingPage.create!(title: "Holiday Hours", slug: "holiday-hours")
    blobs = 3.times.map do |i|
      ActiveStorage::Blob.create_and_upload!(io: file_fixture("pizza.jpg").open, filename: "p#{i}.jpg", content_type: "image/jpeg")
    end
    page.photos.attach(blobs)
    page = MarketingPage.find(page.id)

    assert_queries_match(/active_storage_attachments/, count: 1) do
      blobs.each { |blob| assert_equal blob, page.photo_for("image" => blob.signed_id) }
    end
  end

  test "the /:slug route's list of added pages is kept in memory and cleared when a page changes" do
    store = MarketingPage.custom_slugs_store
    MarketingPage.custom_slugs_store = ActiveSupport::Cache::MemoryStore.new
    refute MarketingPage.custom_slug?("holiday-hours")
    assert_no_queries { refute MarketingPage.custom_slug?("wp-login.php") }

    page = MarketingPage.create!(title: "Holiday Hours", slug: "holiday-hours")
    assert MarketingPage.custom_slug?("holiday-hours")
    refute MarketingPage.custom_slug?("about"), "built-in pages have their own routes"

    page.destroy!
    refute MarketingPage.custom_slug?("holiday-hours")
  ensure
    MarketingPage.custom_slugs_store = store
  end
end
