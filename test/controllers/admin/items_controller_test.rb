require "test_helper"

class Admin::ItemsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/items"
    assert_response :success
  end

  # The old "Status" select filter on archived_at filtered nothing (ransack
  # cast "active" to nil); the Active and Archived scopes do the job.
  test "status is chosen with the scopes, not a filter that did nothing" do
    get "/admin/items"
    assert_select "select[name='q[archived_at_eq]']", 0
    assert_select ".scopes a[href*='scope=archived']"
  end

  test "get items.json" do
    get "/admin/items.json"
    assert_response :success
    json  = @response.body
    assert json =~ /Classic/, "items serialized"
    assert json =~ /Pay it forward/, "items serialized"
    validate_json_schema :admin_items, json
    classic = JSON.parse(json)["items"].find { |i| i["name"] == "Classic" }
    assert_equal [ 5.0, 1 ], classic.values_at("price", "credits"), "the builder's picker shows price and credits"
  end

  # ActiveAdmin pages every index at 250 (default_per_page); past that the
  # builder's picker would have lost items without a word.
  test "items.json is every active item, not the first page" do
    now = Time.current
    Item.insert_all(300.times.map { |i| { name: "Loaf %03d" % i, description: "", created_at: now, updated_at: now } })
    Item.where(name: "Loaf 000").update_all(archived_at: now)

    get "/admin/items.json"
    names = JSON.parse(@response.body)["items"].map { |i| i["name"] }
    assert_equal Item.active.count, names.size
    assert_operator names.size, :>, 250
    assert_includes names, "Loaf 299"
    refute_includes names, "Loaf 000"

    get "/admin/items" # the HTML index still pages
    assert_select "#index_table_items tbody tr", 250
  end

  test "get show" do
    obj = items(:classic)
    get "/admin/items/#{obj.id}"
    assert_response :success
  end

  test "get edit" do
    obj = items(:classic)
    get "/admin/items/#{obj.id}/edit"
    assert_response :success
  end

  test "an image uploaded in admin is named after the item, not the uploaded file" do
    item = items(:classic)
    patch "/admin/items/#{item.id}", params: { item: { image: fixture_file_upload("pizza-imagev23.png", "image/png") } }
    assert_redirected_to "/admin/items/#{item.id}"
    assert_equal "classic.png", item.reload.image.filename.to_s

    get "/admin/items.json"
    path = JSON.parse(response.body)["items"].find { |i| i["id"] == item.id }["imagePath"]
    assert_match %r{/classic\.png\z}, path
    get "/admin/items/#{item.id}"
    assert_select "img[src*='/classic.png']"
    [ path, response.body ].each { |text| refute_includes text, "imagev23" }
  end

  test "archive hides the item and unarchive brings it back" do
    item = items(:classic)

    put "/admin/items/#{item.id}/archive"
    assert_redirected_to "/admin/items/#{item.id}"
    assert item.reload.archived?
    follow_redirect!
    assert_select ".flash_notice", text: /Classic archived/

    put "/admin/items/#{item.id}/unarchive"
    assert_redirected_to "/admin/items/#{item.id}"
    refute item.reload.archived?
    follow_redirect!
    assert_select ".flash_notice", text: /Classic unarchived/
  end

  test "delete_item deletes an item that was never on a menu or in an order" do
    item = Item.create!(name: "Test Loaf", description: "never sold", price: 4)

    assert_difference "Item.count", -1 do
      delete "/admin/items/#{item.id}/delete_item"
    end

    assert_redirected_to "/admin/items"
    follow_redirect!
    assert_select ".flash_notice", text: /Test Loaf permanently deleted/
  end

  test "delete_item refuses an item with menu appearances or orders" do
    item = items(:classic)

    assert_no_difference [ "Item.count", "MenuItem.count", "OrderItem.count" ] do
      delete "/admin/items/#{item.id}/delete_item"
    end

    assert_redirected_to "/admin/items/#{item.id}"
    follow_redirect!
    assert_select ".flash_alert", text: /Cannot delete/
  end
end
