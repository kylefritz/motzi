require "test_helper"

# The marketing site's editable words (MarketingCopy, Admin → Marketing Site)
class MarketingCopyTest < ActiveSupport::TestCase
  def teardown
    Setting.marketing_copy = {}
  end

  test "every block shows its original until someone edits it" do
    assert_equal "Community Bakery", MarketingCopy.text(:home_title)
    refute MarketingCopy.edited?(:home_title)
    MarketingCopy::BLOCKS.each do |block|
      assert block.original.present?, block.key
      assert MarketingCopy::PAGES.key?(block.page), block.key
      assert_includes %i[line lines markdown], block.kind, block.key
    end
  end

  test "an edit is stored; the original text isn't; an emptied box shows nothing" do
    changed = MarketingCopy.update!("banner_hours" => "Closed for winter break starting December 24th.\r\n",
                                    "home_title" => "Community Bakery")
    assert_equal [ "banner_hours" ], changed
    assert_equal({ "banner_hours" => "Closed for winter break starting December 24th." }, Setting.marketing_copy)
    assert MarketingCopy.edited?(:banner_hours)

    # empty means blank (#544), not "back to the original"
    assert_equal [ "banner_hours", "about_title" ], MarketingCopy.update!("banner_hours" => "", "about_title" => "  ")
    assert_equal({ "banner_hours" => "", "about_title" => "" }, Setting.marketing_copy)
    assert MarketingCopy.edited?(:banner_hours)
    assert_equal "", MarketingCopy.text(:banner_hours)
    assert_equal "", MarketingCopy.html(:banner_hours)
    assert_equal "", MarketingCopy.html(:about_title)
    assert_equal [], MarketingCopy.update!("banner_hours" => "", "nope" => "x")
  end

  test "an emptied block of lines or paragraphs renders nothing" do
    MarketingCopy.update!("home_taglines" => "", "home_find_us" => "")
    assert_equal [], MarketingCopy.lines(:home_taglines)
    assert_equal "", MarketingCopy.html(:home_find_us)
  end

  test "put back the original" do
    MarketingCopy.update!("banner_hours" => "", "home_title" => "Neighborhood Bakery")
    assert_equal [ "banner_hours" ], MarketingCopy.reset!(:banner_hours)
    assert_equal MarketingCopy.block(:banner_hours).original, MarketingCopy.text(:banner_hours)
    assert_not MarketingCopy.edited?(:banner_hours)
    assert_equal "Neighborhood Bakery", MarketingCopy.text(:home_title)

    # typing the original back does the same
    assert_equal [ "home_title" ], MarketingCopy.update!("home_title" => "Community Bakery")
    assert_equal({}, Setting.marketing_copy)
    # a reset wins over the box sent with it
    MarketingCopy.update!("home_title" => "Bread")
    MarketingCopy.update!({ "home_title" => "Bread!" }, [ "home_title" ])
    assert_equal({}, Setting.marketing_copy)
  end

  test "a line renders inline; links leaving the site open a new tab" do
    assert_equal %(Pre-order <a href="/menu">Here</a> + Walk-ins Welcome), MarketingCopy.html(:banner_cta)
    Setting.marketing_copy = { "banner_cta" => "See [us](https://example.com) & **soon**" }
    assert_equal %(See <a href="https://example.com" target="_blank" rel="noopener">us</a> &amp; <strong>soon</strong>),
                 MarketingCopy.html(:banner_cta)
  end

  test "a link to javascript:, data: or another host by // shows its words without a link" do
    Setting.marketing_copy = { "banner_cta" => "[x](javascript:alert(1)) [y](JavaScript:alert(1)) [z](data:text/html,hi) [w](//evil.example)" }
    html = MarketingCopy.html(:banner_cta)
    assert_not_includes html, "<a"
    assert_equal "x y z w", html

    Setting.marketing_copy = { "banner_cta" => "[a](/menu) [b](#faq) [c](mailto:info@example.com) [d](tel:+14432721515) [e](http://example.com)" }
    html = MarketingCopy.html(:banner_cta)
    %w[/menu #faq mailto:info@example.com tel:+14432721515 http://example.com].each do |href|
      assert_includes html, %(href="#{href}")
    end
    assert_includes MarketingCopy.html(:contact_phone), %(href="tel:+14432721515")
  end

  test "markdown makes paragraphs and lists; raw HTML is shown as text" do
    html = MarketingCopy.html(:home_find_us)
    assert_includes html, "<li>Thursday/Friday — noon to 6pm</li>"
    assert_includes html, "<strong>2801 Guilford Ave</strong>"

    Setting.marketing_copy = { "home_menu" => "<script>alert(1)</script>" }
    assert_includes MarketingCopy.html(:home_menu), "&lt;script&gt;"
  end

  test "the address is one line per line" do
    assert_equal [ "2801 Guilford Ave", "Baltimore, MD 21218" ], MarketingCopy.lines(:contact_address)
  end

  # 2026-12-10: a `rails runner` in the production container (no UTF-8
  # locale) saved the banner as a binary string and every marketing page 500'd
  # with "incompatible character encodings: UTF-8 and ASCII-8BIT" in the
  # marketing layout (error_events #4111, #4112, #4113, #4114, #4115, #4116, #4117)
  test "a binary string saved or stored outside the form still renders" do
    binary = "We\u2019ll be back".b
    MarketingCopy.update!("banner_hours" => binary)
    assert_equal Encoding::UTF_8, Setting.marketing_copy["banner_hours"].encoding

    Setting.marketing_copy = { "banner_hours" => "Closed \xFF then We\u2019ll".b }
    html = "<p>caf\u00e9 ".dup + MarketingCopy.html(:banner_hours)
    assert_equal Encoding::UTF_8, html.encoding
    assert_includes html, "We\u2019ll"
  end

  test "taglines are one per line" do
    assert_equal [ "Locally Grown Grains", "Freshly Milled Flour" ], MarketingCopy.lines(:home_taglines)
  end
end
