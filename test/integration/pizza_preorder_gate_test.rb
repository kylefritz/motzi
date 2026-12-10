require "test_helper"

# Pizza pre-orders (#449) ship hidden: until Setting.preorders_public is true,
# only admins (Kyle, Russell, Maya and other staff) can see /pizza, the /menu
# Pizza tab (#489), or order from a pre-order menu, and the weekly email leaves it out.
class PizzaPreorderGateTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include StripeStubs

  def setup
    @menu = menus(:pizza_night)
    @day = pickup_days(:pizza_thu)
    @weekly = email_pizza_week_menu!
    menus(:week2).make_current!
    travel_to Time.zone.parse("2026-12-09 10:00") # pre-orders are open
    stub_payment_intent_create
    Setting.preorders_public = false
  end

  def teardown
    Setting.preorders_public = false
    travel_back
  end

  def order_params
    {
      menu_id: @menu.id, pickup_slot_at: Time.zone.parse("2026-12-10 18:00").iso8601,
      cart: [ { item_id: items(:plain_red).id, quantity: 1, pickup_day_id: @day.id, modifier_ids: [] } ],
      email: "pizza.fan@example.com", first_name: "Pizza", last_name: "Fan", phone: "410-555-0100",
      price: items(:plain_red).price, confirmation_token_id: stripe_confirmation_token
    }
  end

  test "hidden from a logged-out visitor" do
    get "/pizza"
    assert_response :not_found
    get "/pizza.json"
    assert_response :not_found

    get "/menu"
    assert_response :success
    assert_select "#react-menu[data-pizza-menu-id]", 0
    assert_no_match "/pizza", response.body

    assert_no_difference "Order.count" do
      post "/orders.json", params: order_params, as: :json
    end
    assert_response :unprocessable_content
  end

  test "hidden from a signed-in member" do
    sign_in users(:ljf)
    get "/pizza"
    assert_response :not_found

    get "/menu"
    assert_select "#react-menu[data-pizza-menu-id]", 0
  end

  test "visible to an admin" do
    sign_in users(:russell)
    get "/pizza"
    assert_response :success
    assert_select "meta[http-equiv='refresh'][content='0; url=/menu#pizza']"

    get "/pizza.json"
    assert_response :success
    assert_equal "Pizza Mazone", JSON.parse(response.body)["menu"]["name"]

    get "/menu"
    assert_select "#react-menu[data-pizza-menu-id='#{@menu.id}']"
  end

  test "the weekly menu email leaves it out until launch" do
    regular = Menu.create!(name: "Week of 12/7", week_id: "26w49")
    regular.pickup_days.create!(pickup_at: Time.zone.parse("2026-12-11 15:00"), order_deadline_at: Time.zone.parse("2026-12-09 22:00"))

    email = MenuMailer.with(user: users(:kyle), menu: regular).weekly_menu_email
    refute_includes email.text_part.body.to_s, "Pizza Mazone"
    refute_includes email.html_part.body.to_s, "/pizza"
  end

  test "launching it shows it to everyone" do
    Setting.preorders_public = true
    get "/pizza"
    assert_response :success

    get "/menu"
    assert_select "#react-menu[data-pizza-menu-id='#{@menu.id}']"
  end
end
