require "test_helper"

# What's New pages: /admin/whats_new for staff, /admin/pizza/whats_new for
# pizza chefs, screenshots behind each entry's audience, and the menu dot.
class WhatsNewPagesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    @admin = users(:kyle)
    @member = users(:jess)
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", pizza_chef: true)
  end

  def admin_entry = WhatsNew.all.find { |e| e.audience == "admins" && e.screenshots.any? }
  def chef_entry = WhatsNew.all.find { |e| e.audience == "chefs" && e.screenshots.any? }
  def shot_path(entry) = "/whats_new/screenshots/#{entry.key}/#{entry.screenshots.first.file}"

  test "staff read every entry, with Show me links and PR links" do
    sign_in @admin
    get "/admin/whats_new"
    assert_response :success
    WhatsNew.all.each { |e| assert_includes response.body, ERB::Util.html_escape(e.title) }
    assert_select "a.wn-show-me[href*='whats_new=']"
    assert_select "a.wn-pr[href^='https://github.com/kylefritz/motzi/pull/']"
    assert_select "#tabs a[data-whats-new='whats-new-menu']", text: /What's new/
  end

  test "a pizza chef is sent to the kitchen's page and reads only chef entries" do
    sign_in @chef
    get "/admin/whats_new"
    assert_redirected_to "/admin/pizza/whats_new"

    follow_redirect!
    assert_response :success
    assert_includes response.body, ERB::Util.html_escape(chef_entry.title)
    assert_not_includes response.body, ERB::Util.html_escape(admin_entry.title)
    assert_select "a.wn-pr", count: 0
    assert_select "a.pk-whats-new[data-whats-new='whats-new-menu']"
  end

  test "a member gets neither page" do
    sign_in @member
    get "/admin/whats_new"
    assert_redirected_to "/"
    get "/admin/pizza/whats_new"
    assert_redirected_to "/"
  end

  test "screenshots are served to the entry's audience and 404 for everyone else" do
    sign_in @admin
    get shot_path(admin_entry)
    assert_response :success
    assert_equal "image/webp", response.media_type

    sign_in @chef
    get shot_path(chef_entry)
    assert_response :success
    get shot_path(admin_entry)
    assert_response :not_found

    sign_in @member
    get shot_path(chef_entry)
    assert_response :not_found
    get "/whats_new/screenshots/#{admin_entry.key}/nope.webp"
    assert_response :not_found
  end

  test "the dot shows until you open What's New" do
    sign_in @admin
    get "/admin/orders"
    assert_select "#tabs .whats-new-dot"

    get "/admin/whats_new"
    assert_not_nil @admin.reload.whats_new_seen_at
    assert_select "#tabs .whats-new-dot", count: 0

    get "/admin/orders"
    assert_select "#tabs .whats-new-dot", count: 0
  end

  test "the kitchen's link has the dot until a chef opens it" do
    sign_in @chef
    get "/admin/pizza/prep"
    assert_select "a.pk-whats-new .whats-new-dot"

    get "/admin/pizza/whats_new"
    get "/admin/pizza/prep"
    assert_select "a.pk-whats-new .whats-new-dot", count: 0
  end
end
