require "test_helper"

# ActiveAdmin emits no viewport meta tag of its own, so a phone used to lay
# every /admin page out at 980px and scale it down to unreadable text.
# config/initializers/active_admin_mobile.rb adds the tag and the script behind
# the responsive shell (app/javascript/entrypoints/admin_mobile.ts).
class AdminMobileShellTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    menus(:week1).make_current!
    sign_in users(:kyle)
  end

  ADMIN_PATHS = {
    "dashboard" => -> { "/admin" },
    "users index" => -> { "/admin/users" },
    "user show" => -> { "/admin/users/#{users(:kyle).id}" },
    "user edit" => -> { "/admin/users/#{users(:kyle).id}/edit" },
    "menus index" => -> { "/admin/menus" },
    "menu show" => -> { "/admin/menus/#{menus(:week1).id}" },
    "orders index" => -> { "/admin/orders" },
    "pickup day show" => -> { "/admin/pickup_days/#{menus(:week1).pickup_days.first.id}" },
    "activity feed" => -> { "/admin/activity_feed" }
  }.freeze

  ADMIN_PATHS.each do |name, path|
    test "#{name} has one viewport meta tag and the admin_mobile script" do
      get instance_exec(&path)

      assert_response :success
      assert_select "head meta[name=viewport]", 1
      assert_select "head meta[name=viewport][content*='width=device-width']", 1
      assert_select "head script[src*='admin_mobile']", 1
    end
  end

  test "admin pages load the stylesheet that carries the phone shell" do
    get "/admin"

    assert_select "head link[rel=stylesheet][href*='active_admin']", 1
  end

  # What the phone top bar and its drawer are built from
  # (app/javascript/lib/adminNavDrawer.ts reads this markup).
  test "the header has a linked site title, the tabs with the current one marked (Pizza beside Menus), and the utility links" do
    get "/admin/users"

    assert_select "#header > #site_title a[href='/admin']", 1
    assert_select "#header > ul#tabs > li.current:not(.has_nested) > a", text: "Users", count: 1
    assert_select "#header > ul#tabs > li.has_nested > a[href='#']", minimum: 2
    assert_select "#header > ul#tabs > li.has_nested#advanced > ul > li > a", minimum: 5
    assert_equal %w[current_user logout],
                 css_select("#header > ul#utility_nav > li").map { |li| li["id"] }
    # bread Menus, then the pizza kitchen, side by side in the tabs
    tabs = css_select("#header > ul#tabs > li > a").map { |a| a.text.strip }
    assert_equal [ "🍞 Menus", "🍕 Pizza" ], tabs[tabs.index("🍞 Menus"), 2]
    assert_select "#tabs #pizza_kitchen a[href='/admin/pizza']", text: "🍕 Pizza"
  end

  test "a page inside a group marks the page's own tab as current" do
    get "/admin/activity_feed"

    assert_select "#header ul#tabs li.current:not(.has_nested) > a[href='/admin/activity_feed']", 1
  end

  test "the pizza kitchen keeps its own single viewport meta tag" do
    get "/admin/pizza"

    assert_response :success
    assert_select "meta[name=viewport]", 1
    assert_select "script[src*='admin_mobile']", 0
  end
end
