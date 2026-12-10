require "test_helper"

# The pizza kitchen's "Note for customers" (the week's menu_note, shown under
# the banner on the Pizza tab) and the chef's logo, which takes the Motzi
# logo's place in the header while the Pizza tab is open.
class PizzaNoteLogoTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    @menu = menus(:pizza_night)
    @weekly = email_pizza_week_menu!
    travel_to Time.zone.parse("2026-12-09 10:00")
    @chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                         password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
    Setting.preorders_public = true
  end

  def teardown
    Setting.preorders_public = false
    Setting.pizza_logo_blob_id = nil
    travel_back
  end

  test "a pizza chef writes the note and customers get it with the menu" do
    sign_in @chef
    get pizza_kitchen_week_path(@menu)
    assert_select "form#pizza-note-form textarea#menu_note"

    patch note_pizza_kitchen_week_path(@menu), params: { menu_note: "  Dough **fermented 3 days**.  " }
    assert_redirected_to pizza_kitchen_week_path(@menu, anchor: "note")
    assert_equal "Dough **fermented 3 days**.", @menu.reload.menu_note

    get "/pizza.json"
    assert_equal "Dough **fermented 3 days**.", JSON.parse(response.body)["menu"]["menuNote"]

    patch note_pizza_kitchen_week_path(@menu), params: { menu_note: "   " }
    assert_nil @menu.reload.menu_note, "a blank note is removed"
  end

  test "a member can't change the note" do
    sign_in users(:ljf)
    assert_no_changes -> { @menu.reload.menu_note } do
      patch note_pizza_kitchen_week_path(@menu), params: { menu_note: "hi" }
    end
  end

  test "the Pizza tab gets the Pizza Mazone logo until the kitchen uploads its own" do
    get "/pizza.json"
    validate_json_schema :preorder, response.body
    assert_match %r{pizza-mazone-logo.*\.png\z}, JSON.parse(response.body)["logo"]

    sign_in @chef
    patch pizza_kitchen_logo_path(week: @menu.id), params: { logo: fixture_file_upload("pizza-imagev23.png", "image/png") }
    assert_redirected_to pizza_kitchen_week_path(@menu, anchor: "logo")
    blob = PizzaKitchen.logo_blob
    assert blob, "the upload is saved"

    get "/pizza.json"
    assert_match %r{\A/rails/active_storage/representations/redirect/}, JSON.parse(response.body)["logo"]

    get pizza_kitchen_week_path(@menu)
    assert_select "details#logo form#pizza-logo-reset"

    delete pizza_kitchen_logo_path(week: @menu.id)
    assert_nil Setting.pizza_logo_blob_id
    get "/pizza.json"
    assert_match %r{pizza-mazone-logo}, JSON.parse(response.body)["logo"]
  end

  test "the logo sits small in the note section, its upload form folded behind Change" do
    sign_in @chef
    get pizza_kitchen_week_path(@menu)
    assert_select "section#note details#logo:not([open])" do
      assert_select "summary img.pk-logo-thumb[alt='Pizza logo']"
      assert_select "summary .pk-logo-toggle", text: /Change/
      assert_select "form#pizza-logo-form input#logo_file[type=file]"
    end
    assert_select "section#logo", false, "the logo no longer has a section of its own"
    assert_select "form#pizza-logo-reset", false, "nothing to reset to before an upload"
  end

  test "a logo that isn't a picture is refused" do
    sign_in @chef
    patch pizza_kitchen_logo_path(week: @menu.id), params: { logo: fixture_file_upload("letterpress.pdf", "application/pdf") }
    assert_redirected_to pizza_kitchen_week_path(@menu, anchor: "logo")
    assert_match(/Logo needs to be a picture/, flash[:alert])
    assert_nil Setting.pizza_logo_blob_id
  end
end
