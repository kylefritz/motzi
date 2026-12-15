require "test_helper"

# The on-page marketing editor (#544): an admin edits a page where it is,
# adds, moves and removes sections, adds pages and hides them, and undoes a save.
class MarketingEditorTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    Setting.homepage = "marketing"
  end

  def teardown
    Setting.homepage = "menu"
    Setting.marketing_copy = {}
  end

  def save_page(slug, **body)
    patch "/marketing_pages/#{slug}", params: body, as: :json
  end

  def text_section(id, heading, body)
    { id: id, type: "text", heading: heading, body: body }
  end

  # --- what each kind of visitor gets ----------------------------------------

  test "visitors and members get the plain page: nothing to edit with" do
    [ nil, users(:ljf) ].each do |user|
      sign_in user if user
      get "/about"
      assert_response :success
      assert_select "[data-copy-key], [data-section-id], [data-field], #marketing-editor, template", 0
      assert_no_match(%r{<script[^>]+marketing_editor}, response.body)
      assert_select "article.page-about > section", 4
      assert_select "article.page-about > header.page-hero h1", "Our Process"
    end
  end

  test "an admin gets the same page marked up for the editor" do
    sign_in users(:russell)
    get "/"
    assert_response :success
    assert_select "#marketing-editor[data-slug=home][data-save-url='/marketing_pages/home']"
    assert_select "[data-sections-root] > section.find-us[data-section-id=home_find_us][data-section-type=builtin]"
    assert_select "h1 span[data-copy-key=home_title][data-copy-kind=line]", "Community Bakery"
    assert_select "div[data-copy-key=home_find_us][data-copy-kind=markdown] ul li", 2
    assert_select "div.me-hero-lines[data-copy-key=home_taglines][data-copy-kind=lines] p.hero-line", 2
    assert_select ".marketing-announcement span[data-copy-key=banner_hours]"
    assert_select "template#me-tpl-text, template#me-tpl-photo, template#me-tpl-button", 3
    assert_match(%r{<script[^>]+marketing_editor}, response.body)

    get "/contact"
    assert_select "address[data-copy-key=contact_address][data-copy-kind=lines]"
    assert_select "form.contact-form[data-section-id=contact_form]"
  end

  # --- saving ---------------------------------------------------------------

  test "an admin changes the banner and a paragraph on the page" do
    sign_in users(:russell)
    save_page "home", copy: { banner_hours: "Closed Dec 24 to Jan 21.", home_menu: "We email **the menu** every week." },
                      sections: MarketingPage.for("home").default_sections
    assert_response :success
    assert_equal "Closed Dec 24 to Jan 21.", Setting.marketing_copy["banner_hours"]
    assert_nil MarketingPage.find_by(slug: "home"), "the layout didn't change, so no row"

    sign_out :user
    get "/"
    assert_select ".marketing-announcement", /Closed Dec 24 to Jan 21\./
    assert_select ".subscriptions-cta strong", "the menu"
    # Admin → Marketing Site (#541) shows the same edit
    sign_in users(:kyle)
    get "/admin/marketing_site"
    assert_select "#ms-block-banner_hours.ms-edited"
  end

  test "an emptied block shows nothing; Put back the original brings it back" do
    sign_in users(:russell)
    save_page "home", copy: { banner_hours: "", home_menu: "" }
    assert_response :success
    assert_equal({ "banner_hours" => "", "home_menu" => "" }, Setting.marketing_copy)

    # the editor is told the block is edited, so it offers Original
    get "/"
    assert_select "[data-copy-key=banner_hours][data-copy-edited]", 1
    assert_select "[data-copy-key=banner_cta][data-copy-edited]", 0
    sign_out :user
    get "/"
    assert_response :success
    assert_no_match "Hours: Thrs/Fri", response.body
    assert_select ".marketing-announcement", 1
    assert_select ".marketing-announcement p", 1, "the emptied line isn't rendered"
    assert_select ".marketing-announcement-cta", /Walk-ins Welcome/
    assert_select ".ms-blank", 0

    sign_in users(:russell)
    save_page "home", reset: [ "banner_hours" ]
    assert_response :success
    assert_equal({ "home_menu" => "" }, Setting.marketing_copy)
    sign_out :user
    get "/"
    assert_select ".marketing-announcement", /Hours: Thrs\/Fri/
  end

  test "an empty banner line isn't rendered; with both empty the banner is gone" do
    # the first line emptied: only the hours line is left
    Setting.marketing_copy = { "banner_cta" => "" }
    get "/"
    assert_select ".marketing-announcement p", 1
    assert_select ".marketing-announcement-cta", 0
    assert_select ".marketing-announcement p", /Hours: Thrs\/Fri/

    # both emptied: no strip on any page
    Setting.marketing_copy = { "banner_cta" => "", "banner_hours" => "" }
    %w[/ /about /subscribe /contact].each do |path|
      get path
      assert_response :success
      assert_select ".marketing-announcement", 0, path
    end

    # an admin still gets the pieces (hidden until Edit page) to type words back in
    sign_in users(:russell)
    get "/"
    assert_select ".marketing-announcement.ms-blank", 1
    assert_select ".marketing-announcement p.ms-blank [data-copy-key]", 2
    Setting.marketing_copy = { "banner_hours" => "" }
    get "/"
    assert_select ".marketing-announcement.ms-blank", 0
    assert_select ".marketing-announcement p.ms-blank [data-copy-key=banner_hours]", 1
    assert_select ".marketing-announcement-cta.ms-blank", 0

    # words back in: the banner is back for visitors
    save_page "home", copy: { banner_hours: "Closed Dec 24 to Jan 21." }
    sign_out :user
    get "/"
    assert_select ".marketing-announcement p", 2
  end

  test "the contact form can be moved but not removed" do
    sign_in users(:maya)
    get "/contact"
    assert_select "[data-section-key=contact_form][data-section-locked]", 1
    assert_select "[data-section-key=contact_details][data-section-locked]", 0

    original = MarketingPage.for("contact").default_sections
    save_page "contact", sections: original.reject { |s| s["key"] == "contact_form" }
    assert_response :success
    assert_nil MarketingPage.find_by(slug: "contact")&.sections, "it went back at the end, where it was"

    # moved up, and everything else removed: still there
    form = original.find { |s| s["key"] == "contact_form" }
    save_page "contact", sections: [ form, original.first ]
    assert_equal %w[contact_form contact_hero], MarketingPage.find_by!(slug: "contact").sections.pluck("key")
    save_page "contact", sections: []
    assert_equal %w[contact_form], MarketingPage.find_by!(slug: "contact").sections.pluck("key")
    sign_out :user
    get "/contact"
    assert_select "form[action='/contact']", 1
  end

  test "an admin adds, moves and removes sections" do
    sign_in users(:maya)
    original = MarketingPage.for("about").default_sections
    added = text_section("s1", "Closed for the holidays", "Back **January 22**.\n\n- Thursday\n- Friday")
    button = { id: "b1", type: "button", label: "Order bread", url: "/menu" }

    # add two between existing sections
    save_page "about", sections: [ original[0], added, *original[1..], button ]
    assert_response :success
    sign_out :user
    get "/about"
    assert_select "article.page-about > *:nth-child(2).ms-text h2", "Closed for the holidays"
    assert_select "article.page-about .ms-text strong", "January 22"
    assert_select "article.page-about .ms-text ul li", 2
    assert_select "article.page-about > .cta-row.ms-button a.cta-primary[href='/menu']", "Order bread"
    assert_select "article.page-about > header.page-hero", 1

    # move the new one to the end and remove a built-in one
    sign_in users(:maya)
    kept = original.reject { |s| s["key"] == "about_milling" }
    save_page "about", sections: [ *kept, button, added ]
    sign_out :user
    get "/about"
    assert_select "article.page-about > *:last-child.ms-text"
    assert_select "h2", text: "Fresh Milling & Whole Grain", count: 0
    assert_select "h2", text: "Local Sourcing"

    # back to the original order: the row stops overriding the code
    sign_in users(:maya)
    save_page "about", sections: original
    assert_nil MarketingPage.find_by!(slug: "about").sections
  end

  test "what's saved is cleaned: unknown sections and unsafe links don't get through" do
    sign_in users(:russell)
    save_page "home", sections: [ { type: "script", body: "x" }, { id: "b", type: "button", label: "Go", url: "javascript:alert(1)" },
                                  text_section("t", "<b>Hi</b>", "<script>alert(1)</script>") ]
    sign_out :user
    get "/"
    assert_select ".ms-button a[href='/']", "Go"
    assert_select ".ms-text script", 0
    assert_match "&lt;script&gt;", response.body
  end

  test "a section with a photo" do
    sign_in users(:russell)
    post "/marketing_pages/about/photos", params: { photo: fixture_file_upload("pizza.jpg", "image/jpeg") }
    assert_response :success
    image = response.parsed_body["image"]
    assert response.parsed_body["url"].present?
    page = MarketingPage.find_by!(slug: "about")
    assert_equal 1, page.photos.count
    assert_nil page.sections, "uploading doesn't change the layout"

    save_page "about", sections: [ *page.default_sections,
                                   { id: "p1", type: "photo", heading: "The oven", body: "It's hot.", image: image, alt: "Loaves in the oven", side: "left" } ]
    sign_out :user
    get "/about"
    assert_select "section.ms-photo.ms-photo--left h2", "The oven"
    assert_select "section.ms-photo figure img[alt='Loaves in the oven'][src*='/rails/active_storage/']"
  end

  test "a photo has to be a picture" do
    sign_in users(:russell)
    post "/marketing_pages/about/photos", params: { photo: fixture_file_upload("heroku_memory_logs.txt", "image/jpeg") }
    assert_response :unprocessable_entity
    assert_match "needs to be a picture", response.parsed_body["error"]
    post "/marketing_pages/about/photos"
    assert_response :unprocessable_entity
  end

  test "only admins save pages and upload photos" do
    chef = User.create!(first_name: "Ezra", last_name: "Chef", email: "ezra@example.com", password: "pizzapizza", pizza_chef: true)
    [ nil, users(:ljf), chef ].each do |user|
      sign_in user if user
      save_page "home", copy: { banner_hours: "hacked" }, sections: []
      assert_includes [ 401, 404 ], response.status
      post "/marketing_pages/home/photos", params: { photo: fixture_file_upload("pizza.jpg", "image/jpeg") }
      assert_includes [ 302, 401, 404 ], response.status
      sign_out :user if user
    end
    assert_equal({}, Setting.marketing_copy)
    assert_equal 0, MarketingPage.count
  end

  # --- new and hidden pages -------------------------------------------------

  test "an admin adds a page, writes it, shows it in the nav, and hides it again" do
    sign_in users(:russell)
    post "/admin/marketing_site/create_page", params: { title: "Holiday Hours", slug: "/holiday-hours", show_in_nav: "1", show_in_footer: "0" }
    assert_redirected_to "/holiday-hours?edit=1"
    page = MarketingPage.find_by!(slug: "holiday-hours")
    assert_not page.hidden?, "a new page is on the site right away"

    follow_redirect!
    assert_response :success
    assert_select "article.page-custom > header.page-hero h1[data-field=heading]", "Holiday Hours"
    assert_select ".ms-hidden-note", 0
    assert_select "#marketing-editor[data-slug='holiday-hours']"
    sign_out :user
    get "/holiday-hours"
    assert_response :success
    sign_in users(:russell)
    patch "/admin/marketing_site/update_page", params: { slug: "holiday-hours", hidden: "1" }
    get "/holiday-hours"
    assert_select ".ms-hidden-note", /This page is hidden/

    save_page "holiday-hours", sections: [ { id: "h", type: "hero", heading: "Holiday Hours", body: "We're closed **Dec 24**." },
                                           text_section("t", "New Year", "Back January 22.") ]
    assert_response :success

    # hidden: a 404 for visitors and members, out of the nav and the sitemap
    sign_out :user
    get "/holiday-hours"
    assert_response :not_found
    get "/"
    assert_select ".marketing-nav a[href='/holiday-hours']", 0
    get "/sitemap.xml"
    assert_no_match "holiday-hours", response.body

    sign_in users(:russell)
    patch "/admin/marketing_site/update_page", params: { slug: "holiday-hours", hidden: "0" }
    sign_out :user
    get "/holiday-hours"
    assert_response :success
    assert_select "title", "Holiday Hours | Motzi"
    assert_select "h1", "Holiday Hours"
    assert_select ".lede strong", "Dec 24"
    assert_select ".marketing-nav a[href='/holiday-hours']", "Holiday Hours"
    assert_select ".marketing-footer-nav a[href='/holiday-hours']", 0
    get "/sitemap.xml"
    assert_match "https://motzibread.com/holiday-hours", response.body

    sign_in users(:russell)
    patch "/admin/marketing_site/update_page", params: { slug: "holiday-hours", hidden: "1" }
    sign_out :user
    get "/holiday-hours"
    assert_response :not_found
  end

  test "a page can't take an address the site already uses" do
    sign_in users(:russell)
    post "/admin/marketing_site/create_page", params: { title: "Menu", slug: "menu" }
    assert_redirected_to "/admin/marketing_site#ms-pages"
    follow_redirect!
    assert_select ".flash", /Couldn't add that page: Slug is already used/
    assert_equal 0, MarketingPage.count
    get "/no-such-page"
    assert_response :not_found
  end

  test "hiding a built-in page: a 404 for visitors, out of the nav and footer, still there for admins" do
    sign_in users(:maya)
    patch "/admin/marketing_site/update_page", params: { slug: "subscribe", hidden: "1" }
    assert MarketingPage.find_by!(slug: "subscribe").hidden?

    get "/subscribe"
    assert_response :success
    assert_select ".ms-hidden-note"
    assert_select "#marketing-editor"

    sign_out :user
    get "/subscribe"
    assert_response :not_found
    get "/about"
    assert_select ".marketing-nav a[href='/subscribe']", 0
    assert_select ".marketing-footer-nav a[href='/subscribe']", 0
    assert_select ".marketing-nav a[href='/about']", "Our Process"
    assert_select ".marketing-footer-nav a[href='/contact']", "Contact Us"

    sign_in users(:ljf)
    get "/subscribe"
    assert_response :not_found
  end

  test "the home page can't be hidden" do
    sign_in users(:maya)
    patch "/admin/marketing_site/update_page", params: { slug: "home", hidden: "1" }
    assert_redirected_to "/admin/marketing_site#ms-pages"
    assert_match(/can't be set on the home page/, flash[:alert])
    refute MarketingPage.for("home").hidden?
    sign_out :user
    get "/"
    assert_response :success
  end

  # --- history --------------------------------------------------------------

  test "an admin undoes a save from the History panel" do
    sign_in users(:russell)
    save_page "home", copy: { home_title: "Neighborhood Bakery" }, sections: MarketingPage.for("home").default_sections.reverse
    get "/"
    assert_select ".hero h1", "Neighborhood Bakery"

    get "/admin/marketing_site"
    assert_select "#ms-pages tr#ms-page-home a.button[href=?]", "/?edit=1", text: "Edit on the page"
    assert_select "#ms-history tbody tr", 2
    assert_select "#ms-history td", "Words: Home: Big title"
    assert_select "#ms-history td", "Started changing “Home”"
    assert_select "#ms-history form input[name=authenticity_token]", 2

    version_ids = css_select("#ms-history input[name=version_id]").map { |i| i["value"] }
    version_ids.each { |id| post "/admin/marketing_site/restore", params: { version_id: id } }
    assert_redirected_to "/admin/marketing_site#ms-history"

    sign_out :user
    get "/"
    assert_select ".hero h1", "Community Bakery"
    assert_equal "hero", css_select("main section").first["class"]
  end

  test "members can't add, hide or restore" do
    sign_in users(:ljf)
    post "/admin/marketing_site/create_page", params: { title: "Mine", slug: "mine" }
    patch "/admin/marketing_site/update_page", params: { slug: "about", hidden: "1" }
    assert_equal 0, MarketingPage.count
  end
end
