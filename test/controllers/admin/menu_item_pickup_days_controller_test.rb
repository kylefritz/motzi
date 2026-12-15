require "test_helper"

class Admin::MenuItemPickupDaysControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    sign_in users(:kyle)
  end

  test "get show links back to its menu" do
    mipd = menu_item_pickup_days(:w1_classic_thurs)
    get "/admin/menu_item_pickup_days/#{mipd.id}"
    assert_response :success
    assert_select ".breadcrumb a[href=?]", "/admin/menus/#{mipd.menu_item.menu_id}"
  end

  # The generated HTML forms listed every menu item ever (~7k options), and
  # nothing linked to the index (~515 queries on production data).
  test "no index, new or edit pages" do
    assert_no_route :get, "/admin/menu_item_pickup_days"
    assert_no_route :get, "/admin/menu_item_pickup_days/#{menu_item_pickup_days(:w1_classic_thurs).id}/edit"
    get "/admin/menu_item_pickup_days/new"
    assert_response :not_found
  end

  # The menu builder (Builder.tsx) still creates and updates them as JSON.
  test "the menu builder's JSON create and update still work" do
    mipd = menu_item_pickup_days(:w1_classic_thurs)

    patch "/admin/menu_item_pickup_days/#{mipd.id}.json", params: { menu_item_pickup_day: { limit: 7 } }
    assert_response :success
    assert_equal 7, mipd.reload.limit

    sat = menu_item_pickup_days(:w1_classic_sat)
    attrs = { menu_item_id: sat.menu_item_id, pickup_day_id: sat.pickup_day_id }
    sat.destroy!
    assert_difference -> { MenuItemPickupDay.count }, 1 do
      post "/admin/menu_item_pickup_days.json", params: { menu_item_pickup_day: attrs }
    end
    assert_response :success
  end
end
