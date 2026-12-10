require "test_helper"

class Admin::CreditItemsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/credit_items"
    assert_response :success
  end

  test "get show" do
    ci = CreditItem.first
    get "/admin/credit_items/#{ci.id}"
    assert_response :success
  end

  test "get edit" do
    ci = CreditItem.first
    get "/admin/credit_items/#{ci.id}/edit"
    assert_response :success
  end

  test "new form has the member picker, not a select of every user" do
    get "/admin/credit_items/new"
    assert_response :success
    assert_select "select[name='credit_item[user_id]']", 0
    assert_select "div[data-user-picker][data-name='credit_item[user_id]']"
  end

  test "new form prefills the member from the query string" do
    get "/admin/credit_items/new", params: { credit_item: { user_id: users(:jess).id } }
    assert_response :success
    assert_select "div[data-user-picker][data-user-id='#{users(:jess).id}']"
  end

  test "edit form starts with the credit item's member" do
    get "/admin/credit_items/#{credit_items(:ljf).id}/edit"
    assert_select "div[data-user-picker][data-user-id='#{users(:ljf).id}']"
  end

  test "create takes user_id from the picker" do
    assert_difference -> { users(:jess).credit_items.count }, 1 do
      post "/admin/credit_items", params: { credit_item: { user_id: users(:jess).id, memo: "promo", quantity: 4 } }
    end
    assert_redirected_to "/admin/credit_items/#{CreditItem.order(:id).last.id}"
  end
end
