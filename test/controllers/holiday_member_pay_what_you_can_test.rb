require "test_helper"

# A member who opens the holiday menu from their menu email (?uid=) or signed
# in, chooses $0 with pay what you can, and types their own email at checkout.
# Production refused every one of these with "Email passed as param — Please
# use a link from a menu email or sign in", although they had used that link
# (error_events #4157, #4158, #4165, #4169). The guard against placing a free
# order in someone else's name by email still holds.
class HolidayMemberPayWhatYouCanTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    menus(:week2).make_current!
    @menu = Menu.create!(name: "Holiday Orders", week_id: "26w51", menu_type: "holiday", subscriber_note: "")
    @day = @menu.pickup_days.create!(pickup_at: 3.days.from_now, order_deadline_at: 2.days.from_now)
    @special = Item.create!(name: "Persimmon Bread", description: "loaf", price: 16, credits: 1)
    menu_item = @menu.menu_items.create!(item: @special, subscriber: false, marketplace: true, pay_what_you_can: true)
    menu_item.menu_item_pickup_days.create!(pickup_day: @day)
    @menu.open_for_orders!

    @member = User.create!(first_name: "Holly", last_name: "Member", email: "holly@motzi.test")
    @other = User.create!(first_name: "Other", last_name: "Member", email: "other@motzi.test")
  end

  test "error_events #4157: a member from their email link pays $0 with their own email" do
    assert_difference -> { @member.orders.count } do
      place(email: " Holly@motzi.test ", uid: @member.hashid)
    end
    assert_response :success
    order = @member.orders.last
    assert_equal @menu, order.menu
    assert_equal 0, order.stripe_charge_amount
  end

  test "error_events #4165: a signed-in member pays $0 with their own email" do
    sign_in @member
    assert_difference -> { @member.orders.count } do
      place(email: @member.email)
    end
    assert_response :success
  end

  test "a member's link can't place a $0 order in another member's name" do
    assert_no_difference -> { Order.count } do
      place(email: @other.email, uid: @member.hashid)
    end
    assert_response :unprocessable_content
    assert_match "open the menu from your menu email or sign in", JSON.parse(response.body)["message"]
  end

  test "error_events #4158, #4169: without the link, a member's email still can't place a $0 order" do
    assert_no_difference -> { Order.count } do
      place(email: @member.email)
    end
    assert_response :unprocessable_content
    message = JSON.parse(response.body)["message"]
    assert_match "That email belongs to a Motzi member", message
    refute_match "Email passed as param", message
  end

  private

  def place(email:, **extra)
    post "/orders.json", params: {
      menu_id: @menu.id, first_name: "Holly", last_name: "Member", email: email, phone: "555-0100",
      cart: [ { item_id: @special.id, quantity: 1, pickup_day_id: @day.id } ], price: 0, **extra
    }, as: :json
  end
end
