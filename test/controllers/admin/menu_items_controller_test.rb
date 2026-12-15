require "test_helper"

class Admin::MenuItemsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  # Nothing linked to the index (~530 queries on production data).
  test "no index" do
    assert_no_route :get, "/admin/menu_items"
  end

  test "get show links back to its menu" do
    obj = Menu.current.menu_items.first
    get "/admin/menu_items/#{obj.id}"
    assert_response :success
    assert_select ".breadcrumb a[href=?]", "/admin/menus/#{obj.menu_id}"
  end

  test "get edit" do
    obj = Menu.current.menu_items.first
    get "/admin/menu_items/#{obj.id}/edit"
    assert_response :success
  end

  test "deleting from the show page goes back to the menu" do
    obj = Menu.current.menu_items.first
    delete "/admin/menu_items/#{obj.id}"
    assert_redirected_to "/admin/menus/#{obj.menu_id}"
  end
end
