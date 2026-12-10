require "test_helper"

# Admin → Marketing Site: the bakers change the words on the marketing pages
class AdminMarketingSiteTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    Setting.homepage = "marketing"
  end

  def teardown
    Setting.homepage = "menu"
    Setting.marketing_copy = {}
  end

  test "an admin changes the banner and it's on every page right away" do
    sign_in users(:kyle)
    get "/admin/marketing_site"
    assert_response :success
    assert_select "#header ul#tabs a", text: "Marketing Site"
    assert_select "textarea#copy_banner_hours", MarketingCopy.block(:banner_hours).original
    assert_select "input#copy_home_title[value=?]", "Community Bakery"
    assert_select "textarea#copy_home_find_us", /2801 Guilford Ave/
    assert_select "form.ms-form input[name=authenticity_token]", 1

    winter = "Closed for winter break starting December 24th. We'll be back open on Friday January 22."
    patch "/admin/marketing_site/update", params: { copy: { banner_hours: winter, home_title: "Community Bakery" } }
    assert_redirected_to "/admin/marketing_site"
    follow_redirect!
    assert_select ".flash", /Saved\. Live on the site now: Banner: Second line \(hours, holiday closings\)\./
    assert_select "#ms-block-banner_hours.ms-edited .ms-tag", "Edited"
    assert_select "#ms-block-banner_hours .ms-original pre", /Hours: Thrs\/Fri/
    assert_select "#ms-block-banner_hours button.ms-reset[form=ms-reset-form][name='reset[]'][value=banner_hours]", "Put back the original"
    assert_select "#ms-block-home_title button.ms-reset", 0
    assert_select "form#ms-reset-form input[name=authenticity_token]", 1

    # an emptied box shows nothing; Put back the original brings the words back
    patch "/admin/marketing_site/update", params: { copy: { banner_hours: "" } }
    get "/"
    assert_no_match "We'll be back open", response.body
    assert_no_match "Hours: Thrs/Fri", response.body
    patch "/admin/marketing_site/update", params: { reset: [ "banner_hours" ] }
    follow_redirect!
    assert_select ".flash", /Saved\. Live on the site now: Banner: Second line/
    assert_select "#ms-block-banner_hours.ms-edited", 0
    patch "/admin/marketing_site/update", params: { copy: { banner_hours: winter } }

    %w[/ /about /subscribe /contact].each do |path|
      get path
      assert_select ".marketing-announcement", /We'll be back open on Friday January 22\./, path
    end
    get "/"
    assert_select ".hero h1", "Community Bakery"
  end

  test "edits show on each page" do
    Setting.marketing_copy = { "about_motzi" => "We bake **bread**.", "subscribe_title" => "Join Us",
                               "contact_phone" => "Call [us](tel:+14435550100)", "home_taglines" => "One\nTwo\nThree" }
    get "/about"
    assert_select "section strong", "bread"
    get "/subscribe"
    assert_select "h1", "Join Us"
    get "/contact"
    assert_select ".contact-details a[href='tel:+14435550100']", "us"
    get "/"
    assert_equal %w[One Two Three], css_select(".hero-line").map(&:text)
  end

  test "members can't edit the site" do
    sign_in users(:ljf)
    patch "/admin/marketing_site/update", params: { copy: { banner_hours: "hi" } }
    assert_equal({}, Setting.marketing_copy)
  end
end
