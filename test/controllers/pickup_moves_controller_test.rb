require "test_helper"

# #608: "Can't make it today?" from the pickup reminder email
class PickupMovesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @thu = pickup_days(:w1_d1_thurs)
    @sat = pickup_days(:w1_d2_sat)
    @token = PickupMove.token_for(users(:kyle), @thu)
  end

  test "the link only asks; nothing moves until the member confirms" do
    travel_to @thu.pickup_at - 4.hours do
      get pickup_move_path(token: @token)
    end
    assert_response :success
    assert_select "h1", "Can't make it Thursday?"
    assert_select "button", "Pick up Sat 1/5 instead"
    assert_equal @thu, order_items(:k_w1_pumpkin_day1).reload.pickup_day
  end

  test "confirming moves the pickup and notes it for staff" do
    travel_to @thu.pickup_at - 4.hours do
      assert_difference -> { ActiveAdmin::Comment.where(resource: users(:kyle)).count }, 1 do
        post pickup_move_path, params: { token: @token }
      end
    end
    assert_response :success
    assert_select "h1", "See you Sat 1/5!"
    assert_equal @sat, order_items(:k_w1_pumpkin_day1).reload.pickup_day
    assert_equal @thu, order_items(:a_w1_class).reload.pickup_day, "only this member"
    assert_equal "pickup_moved", ActivityEvent.last.action
  end

  test "a second tap after moving says there's nothing left to move" do
    travel_to @thu.pickup_at - 4.hours do
      post pickup_move_path, params: { token: @token }
      post pickup_move_path, params: { token: @token }
      assert_redirected_to pickup_move_path(token: @token)
      follow_redirect!
    end
    assert_select "h1", "Nothing to move"
    assert_equal @sat, order_items(:k_w1_pumpkin_day1).reload.pickup_day
  end

  test "the link expires after its pickup date" do
    travel_to @thu.pickup_at + 1.day do
      get pickup_move_path(token: @token)
      assert_response :not_found
      post pickup_move_path, params: { token: @token }
      assert_response :not_found
    end
    assert_select "h1", "This link has expired"
    assert_equal @thu, order_items(:k_w1_pumpkin_day1).reload.pickup_day
  end

  test "a bad token moves nothing" do
    post pickup_move_path, params: { token: "nope" }
    assert_response :not_found
    get pickup_move_path
    assert_response :not_found
  end

  test "the last pickup day of the week has nowhere to go" do
    token = PickupMove.token_for(users(:ljf), @sat)
    travel_to @sat.pickup_at - 2.hours do
      get pickup_move_path(token: token)
    end
    assert_select "h1", "This is the last pickup of the week"
    assert_select "button", count: 0
  end
end
