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

  def pizza_chef
    User.create!(first_name: "Ezra", last_name: "Chef", email: "ezra.chef@example.com",
                 password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
  end

  test "visible to a pizza chef, who can preview any pizza week" do
    sign_in pizza_chef
    get "/pizza.json"
    assert_response :success
    assert_equal "Pizza Mazone", JSON.parse(response.body)["menu"]["name"]

    get "/menu"
    assert_select "#react-menu[data-pizza-menu-id='#{@menu.id}']"

    draft = Menu.create!(name: "Draft pizza", week_id: "26w53", menu_type: "preorder")
    get "/menu", params: { pizza_menu_id: draft.id }
    assert_select "#react-menu[data-pizza-menu-id='#{draft.id}']"
    get "/pizza.json", params: { menu_id: draft.id }
    assert_equal "Draft pizza", JSON.parse(response.body)["menu"]["name"]
  end

  test "a member can't preview another pizza week" do
    Setting.preorders_public = true
    draft = Menu.create!(name: "Draft pizza", week_id: "26w53", menu_type: "preorder")
    sign_in users(:ljf)
    get "/menu", params: { pizza_menu_id: draft.id }
    assert_select "#react-menu[data-pizza-menu-id='#{@menu.id}']"
  end

  test "a pizza chef can order from a pizza week before it opens" do
    @weekly.update!(emailed_at: nil) # not open yet
    chef = pizza_chef
    sign_in chef

    get "/pizza.json"
    menu = JSON.parse(response.body)["menu"]
    assert_equal "opens_with_weekly_menu", menu["orderingStatus"]
    assert menu["adminCanOrder"]

    assert_difference "Order.count", 1 do
      post "/orders.json", params: order_params.except(:email, :first_name, :last_name, :phone), as: :json
    end
    assert_response :success
    assert_equal chef.id, Order.last.user_id
  end

  # A chef's or admin's menu-email link (?uid=) can be forwarded: it orders as
  # them, but staff powers come only from signing in.
  test "a staff member's ?uid= link doesn't make whoever holds it staff" do
    @weekly.update!(emailed_at: nil) # not open yet
    chef = pizza_chef

    [ chef, users(:russell) ].each do |staff|
      get "/pizza.json", params: { uid: staff.hashid }
      assert_response :not_found

      get "/menu", params: { uid: staff.hashid }
      assert_response :success
      assert_select "#react-menu[data-pizza-menu-id]", 0
      assert_no_match "Admin Site", response.body
      assert_no_match "Pizza kitchen", response.body
      assert_select "script[src*=ask_kyle]", 0

      assert_no_difference "Order.count" do
        post "/orders.json", params: order_params.except(:email, :first_name, :last_name, :phone).merge(uid: staff.hashid), as: :json
      end
      assert_response :unprocessable_content
    end
  end

  test "a pizza chef can't order after ordering closes" do
    chef = pizza_chef
    sign_in chef
    travel_to @day.order_deadline_at + 1.minute do
      get "/pizza.json"
      refute JSON.parse(response.body)["menu"]["adminCanOrder"]

      assert_no_difference "Order.count" do
        post "/orders.json", params: order_params.except(:email, :first_name, :last_name, :phone), as: :json
      end
    end
  end

  test "a pizza chef can't order from a bread menu that isn't open" do
    sign_in pizza_chef
    closed = menus(:week1)
    assert_no_difference "Order.count" do
      post "/orders.json", params: order_params.merge(menu_id: closed.id), as: :json
    end
    assert_response :unprocessable_content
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
