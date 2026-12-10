require "test_helper"

class MenuItemAdderTest < ActiveSupport::TestCase
  setup do
    @menu = menus(:week2) # classic, rye, donuts; Thursday and Saturday
    @thursday, @saturday = pickup_days(:w2_d1_thurs), pickup_days(:w2_d2_sat)
  end

  test "adds an existing item with the builder's defaults" do
    result = MenuItemAdder.call(menu: @menu, item: items(:pumpkin), pickup_day_ids: [ @thursday.id, @saturday.id ])

    assert result.ok?
    menu_item = result.menu_item
    assert_equal items(:pumpkin), menu_item.item
    assert_equal [ true, true, true, "day", nil ],
                 menu_item.values_at(:subscriber, :marketplace, :pay_what_you_can, :limit_type, :weekly_limit)
    assert_equal [ @thursday.id, @saturday.id ].sort, menu_item.menu_item_pickup_days.pluck(:pickup_day_id).sort
    assert_equal [ nil ], menu_item.menu_item_pickup_days.pluck(:limit).uniq
  end

  test "takes the audience, pricing, limits and limit type it's given" do
    result = MenuItemAdder.call(
      menu: @menu, item: items(:pumpkin), subscriber: false, marketplace: true, pay_what_you_can: false,
      pickup_day_ids: [ @thursday.id.to_s, @saturday.id.to_s ], limits: { @thursday.id.to_s => 0, @saturday.id => 8 },
      limit_type: "week", weekly_limit: 20
    )

    menu_item = result.menu_item
    assert_equal [ false, true, false, "week", 20 ],
                 menu_item.values_at(:subscriber, :marketplace, :pay_what_you_can, :limit_type, :weekly_limit)
    assert_equal({ @thursday.id => 0, @saturday.id => 8 }, menu_item.menu_item_pickup_days.pluck(:pickup_day_id, :limit).to_h)
  end

  test "refuses an item that's already on the menu" do
    assert_no_difference [ "MenuItem.count", "MenuItemPickupDay.count" ] do
      result = MenuItemAdder.call(menu: @menu, item: items(:rye), pickup_day_ids: [ @thursday.id ])
      refute result.ok?
      assert_equal "Rye Five Ways is already on this menu.", result.error
      assert_nil result.menu_item
    end
  end

  test "refuses when there's no item, or a limit that doesn't add up" do
    assert_match "isn't in the item list", MenuItemAdder.call(menu: @menu, item: nil).error
    assert_equal "Limit type must be day or week.", MenuItemAdder.call(menu: @menu, item: items(:pumpkin), limit_type: "month").error
    assert_no_difference "MenuItem.count" do
      result = MenuItemAdder.call(menu: @menu, item: items(:pumpkin), weekly_limit: -1)
      assert_match "Weekly limit", result.error
    end
  end

  test "only puts the item on this menu's pickup days" do
    other = pickup_days(:w1_d1_thurs)
    result = MenuItemAdder.call(menu: @menu, item: items(:pumpkin), pickup_day_ids: [ other.id, @saturday.id ])
    assert_equal [ @saturday.id ], result.menu_item.menu_item_pickup_days.pluck(:pickup_day_id)
  end

  test "appends after the highest sort order" do
    @menu.menu_items.each_with_index { |mi, i| mi.update!(sort_order: (i + 1) * 10) }
    result = MenuItemAdder.call(menu: @menu, item: items(:pumpkin))
    assert_equal 31, result.menu_item.sort_order
    assert_equal result.menu_item, @menu.sorted_menu_items.last
  end

  test "numbers a menu that has items without a sort order, so the new item is last" do
    first = menu_items(:w2_donut)
    first.update!(sort_order: 5)
    shown = @menu.reload.sorted_menu_items

    result = MenuItemAdder.call(menu: @menu, item: items(:pumpkin))

    assert_equal shown + [ result.menu_item ], @menu.reload.sorted_menu_items, "the order people saw is kept"
    assert_equal [ 1, 2, 3, 4 ], @menu.sorted_menu_items.map(&:sort_order)
    assert_equal first, @menu.sorted_menu_items.first
  end

  test "an empty menu's first item is number 1, and a given sort order is kept" do
    menu = Menu.create!(name: "new", week_id: "98w01")
    assert_equal 1, MenuItemAdder.call(menu: menu, item: items(:classic)).menu_item.sort_order
    assert_equal 9, MenuItemAdder.call(menu: menu, item: items(:rye), sort_order: 9).menu_item.sort_order
  end

  test "creates a new item and puts it on the menu in one go" do
    assert_difference [ "Item.count", "MenuItem.count" ], 1 do
      result = MenuItemAdder.call(
        menu: @menu, item_attributes: { name: "Olive Loaf", description: "Castelvetrano", price: "7.5", credits: "2" },
        pickup_day_ids: [ @thursday.id ]
      )
      assert result.ok?
      assert_equal [ "Olive Loaf", "Castelvetrano", 7.5, 2 ],
                   [ result.item.name, result.item.description, result.item.price.to_f, result.item.credits ]
      assert_equal result.item, result.menu_item.item
      assert_equal [ @thursday.id ], result.menu_item.menu_item_pickup_days.pluck(:pickup_day_id)
      refute result.item.archived?
    end
  end

  test "a new item needs a name, a price and credits" do
    assert_no_difference [ "Item.count", "MenuItem.count" ] do
      result = MenuItemAdder.call(menu: @menu, item_attributes: { name: "  ", price: "-1", credits: "" })
      refute result.ok?
      assert_equal({ name: "Name is needed.", price: "Price must be more than $0.", credits: "Credits must be 1 or more." },
                   result.errors)
      assert_equal "Name is needed.", result.error
    end
  end

  test "a new item can't take the name of an active item, but can reuse an archived one's" do
    result = MenuItemAdder.call(menu: @menu, item_attributes: { name: "pumpkin", price: 5, credits: 1 })
    assert_equal "There's already an item called Pumpkin. Add that one instead.", result.errors[:name]

    items(:pumpkin).archive!
    assert MenuItemAdder.call(menu: @menu, item_attributes: { name: "Pumpkin", price: 5, credits: 1 }).ok?
  end

  test "if the menu item can't be saved, the new item isn't either" do
    assert_no_difference [ "Item.count", "MenuItem.count" ] do
      result = MenuItemAdder.call(menu: @menu, item_attributes: { name: "Olive Loaf", price: 5, credits: 1 }, weekly_limit: -3)
      refute result.ok?
    end
  end

  test "checks a new item's photo" do
    pdf = Rack::Test::UploadedFile.new(file_fixture("letterpress.pdf"), "image/jpeg")
    upload = ActionDispatch::Http::UploadedFile.new(tempfile: pdf.tempfile, filename: "loaf.jpg", type: "image/jpeg")
    assert_no_difference "Item.count" do
      result = MenuItemAdder.call(menu: @menu, item_attributes: { name: "Olive Loaf", price: 5, credits: 1 }, image: upload)
      assert_equal({ photo: "Photo needs to be a picture (JPEG, PNG, HEIC or WebP)." }, result.errors)
    end
  end
end
