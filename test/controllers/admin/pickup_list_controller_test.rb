require "test_helper"

class Admin::PickupListControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week_26w15).make_current!
    menus(:passover_2026).make_current!
    sign_in users(:kyle)
  end

  test "pickup list for date with only regular orders (week1)" do
    menus(:week1).make_current!
    get "/admin/pickup_lists/2019-01-03"
    assert_response :redirect
    follow_redirect!
    assert_response :success

    assert_el_count 1, "#pickup-list"
    assert_el_count 2, "#pickup-list tbody tr", "adrian and kyle have orders on Thu Jan 3"
  end

  test "pickup list for date with both regular and holiday orders" do
    get "/admin/pickup_lists/2026-09-25"
    assert_response :redirect
    follow_redirect!
    assert_response :success

    assert_el_count 1, "#pickup-list"
    # kyle has regular (classic, rye) + holiday (almond cake), ljf has holiday (matzo toffee)
    assert_el_count 2, "#pickup-list tbody tr", "kyle and ljf both have orders on Sep 25"
  end

  test "pickup list by-item tab shows items from both menus" do
    get "/admin/pickup_lists/2026-09-25"
    follow_redirect!
    assert_response :success

    # 4 items: Almond Cake, Classic, Matzo Toffee, Rye — each in a column div
    assert_el_count 4, ".columns .column h3", "almond cake, classic, matzo toffee, rye"
  end

  # Dates are Eastern, but pickup_at is stored in UTC: a 9pm pickup is already
  # "tomorrow" in UTC, so its Pickup List link 404'd.
  test "pickup list finds an evening pickup by its Eastern date" do
    evening = menus(:week1).pickup_days.create!(
      pickup_at: Time.zone.parse("2019-01-04 9:00 PM"),
      order_deadline_at: Time.zone.parse("2019-01-03 10:00 PM")
    )

    get "/admin/pickup_lists/2019-01-04"
    assert_redirected_to "/admin/pickup_days/#{evening.id}"

    get "/admin/pickup_lists/2019-01-05"
    assert_redirected_to "/admin/pickup_days/#{pickup_days(:w1_d2_sat).id}"
  end

  test "pickup day page lists an evening pickup's orders with the rest of that Eastern date" do
    menus(:week1).make_current!
    evening = menus(:week1).pickup_days.create!(
      pickup_at: Time.zone.parse("2019-01-03 9:00 PM"),
      order_deadline_at: Time.zone.parse("2019-01-01 10:00 PM")
    )
    order_items(:ljf_w1_classic_day2).update!(pickup_day: evening)

    get "/admin/pickup_days/#{pickup_days(:w1_d1_thurs).id}"
    assert_response :success
    assert_el_count 3, "#pickup-list tbody tr", "adrian and kyle at 3pm, ljf at 9pm, all on Thu Jan 3"

    get "/admin/pickup_days/#{pickup_days(:w1_d2_sat).id}"
    assert_response :success
    assert_el_count 0, "#pickup-list tbody tr", "nothing left on Sat Jan 5"
  end

  test "pickup list 404s for date with no pickup days" do
    get "/admin/pickup_lists/2099-01-01"
    assert_response :not_found
  end

  test "pickup list returns 400 for malformed date" do
    get "/admin/pickup_lists/not-a-date"
    assert_response :bad_request
  end

  # #608: a member or two a week asks to come the next day
  test "each row offers to move the member to the next pickup day" do
    menus(:week1).make_current!
    get "/admin/pickup_days/#{pickup_days(:w1_d1_thurs).id}"
    assert_response :success

    assert_select ".ap-pickup-row .ap-move", count: 2, text: "Move to Sat 1/5"
    assert_select "[data-whats-new='pickup-move']", count: 1
    assert_select "form[action='/admin/pickup_days/#{pickup_days(:w1_d1_thurs).id}/move_to_next_day?user_id=#{users(:kyle).id}']"
  end

  test "no move on the last pickup day of the week" do
    menus(:week1).make_current!
    get "/admin/pickup_days/#{pickup_days(:w1_d2_sat).id}"
    assert_response :success

    assert_select ".ap-pickup-row", count: 1
    assert_select ".ap-move", count: 0
  end

  test "moving a member puts them on the next day's list and notes it on their page" do
    menus(:week1).make_current!
    thu = pickup_days(:w1_d1_thurs)
    sat = pickup_days(:w1_d2_sat)

    assert_difference -> { ActiveAdmin::Comment.where(resource: users(:kyle)).count }, 1 do
      post "/admin/pickup_days/#{thu.id}/move_to_next_day", params: { user_id: users(:kyle).id }
    end
    assert_redirected_to "/admin/pickup_days/#{thu.id}"
    assert_match "Moved #{users(:kyle).name} to Sat 1/5", flash[:notice]
    assert_equal sat, order_items(:k_w1_pumpkin_day1).reload.pickup_day

    follow_redirect!
    assert_select "#pickup-list tbody tr", count: 1, message: "only adrian is left on Thursday"

    get "/admin/pickup_days/#{sat.id}"
    assert_select "#pickup-list tbody tr", count: 2, message: "kyle joins ljf on Saturday"
  end

  test "moving from the last day of the week says why it can't" do
    sat = pickup_days(:w1_d2_sat)
    post "/admin/pickup_days/#{sat.id}/move_to_next_day", params: { user_id: users(:ljf).id }
    assert_redirected_to "/admin/pickup_days/#{sat.id}"
    assert_match "nothing to move", flash[:alert]
    assert_equal sat, order_items(:ljf_w1_classic_day2).reload.pickup_day
  end
end
