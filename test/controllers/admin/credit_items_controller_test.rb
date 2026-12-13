require "test_helper"

class Admin::CreditItemsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper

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

  test "new form offers to email the member" do
    get "/admin/credit_items/new"
    assert_select "input[type=checkbox][name=notify_member]:not([checked])"
  end

  test "ticking 'Email the member' emails them about the credits" do
    assert_enqueued_email_with ConfirmationMailer, :credits_added_email,
                               params: ->(p) { p[:credit_item].memo == "promo" } do
      post "/admin/credit_items", params: { notify_member: "1", credit_item: { user_id: users(:jess).id, memo: "promo", quantity: 4 } }
    end
  end

  test "leaving the box unticked sends nothing" do
    assert_no_enqueued_emails do
      post "/admin/credit_items", params: { credit_item: { user_id: users(:jess).id, memo: "promo", quantity: 4 } }
    end
  end

  test "the user page's form (JSON) emails the member when asked" do
    assert_enqueued_emails 1 do
      post "/admin/credit_items.json", params: { memo: "sorry!", quantity: 2, userId: users(:jess).id, notifyMember: true },
                                       as: :json
    end
    assert_response :success
    assert_equal 2, users(:jess).credit_items.order(:id).last.quantity
  end

  test "the user page's form (JSON) sends nothing unticked" do
    assert_no_enqueued_emails do
      post "/admin/credit_items.json", params: { memo: "", quantity: 2, userId: users(:jess).id, notifyMember: false },
                                       as: :json
    end
  end

  test "a zero adjustment sends nothing even when ticked" do
    assert_no_enqueued_emails do
      post "/admin/credit_items", params: { notify_member: "1", credit_item: { user_id: users(:jess).id, quantity: 0 } }
    end
  end

  test "the user page's Add credits form shows the member's name on the email box" do
    get "/admin/users/#{users(:jess).id}"
    assert_select "#react-credits[data-member-name=?]", users(:jess).first_name
  end
end
