require "test_helper"

class PickupMoveTest < ActiveSupport::TestCase
  test "moves a member's items to the next pickup day of the menu" do
    move = PickupMove.new(user: users(:kyle), date: Date.new(2019, 1, 3))
    assert move.possible?
    assert_equal "Sat 1/5", move.label

    move.move!

    assert_equal pickup_days(:w1_d2_sat), order_items(:k_w1_pumpkin_day1).reload.pickup_day
    assert_equal pickup_days(:w1_d1_thurs), order_items(:a_w1_class).reload.pickup_day, "other members stay"
  end

  test "moves items from every menu picking up that date" do
    move = PickupMove.new(user: users(:kyle), date: Date.new(2026, 9, 25))
    assert move.possible?
    assert_equal "Sat 9/26", move.label

    move.move!

    assert_equal pickup_days(:w26w15_sat), order_items(:k_w26_classic_fri).reload.pickup_day
    assert_equal pickup_days(:w26w15_sat), order_items(:k_w26_rye_fri).reload.pickup_day
    assert_equal pickup_days(:passover_sat), order_items(:k_passover_almond_fri).reload.pickup_day
  end

  test "the last pickup day of the week has nowhere to move to" do
    move = PickupMove.new(user: users(:ljf), date: Date.new(2019, 1, 5))
    assert_not move.possible?
    assert_nil PickupMove.next_day(pickup_days(:w1_d2_sat))
    assert_raises(PickupMove::Error) { move.move! }
    assert_equal pickup_days(:w1_d2_sat), order_items(:ljf_w1_classic_day2).reload.pickup_day
  end

  test "pizza nights don't move" do
    assert_nil PickupMove.next_day(pickup_days(:pizza_thu))
  end

  test "nothing to move on a day the member has no items" do
    move = PickupMove.new(user: users(:adrian), date: Date.new(2019, 1, 5))
    assert_not move.possible?
  end

  test "label says the next day when items go to different dates" do
    assert_equal "the next day", PickupMove.label([ pickup_days(:w1_d2_sat), pickup_days(:w2_d2_sat) ])
  end
end
