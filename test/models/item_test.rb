require "test_helper"

class ItemTest < ActiveSupport::TestCase
  test "pay_it_forward?" do
    assert items(:pay_it_forward).pay_it_forward?
    refute items(:classic).pay_it_forward?
    refute items(:rye).pay_it_forward?
  end

  # Regression for error_events #2218 (PG::AmbiguousColumn on LOWER(name)).
  test "default name ordering survives joins to tables that also have a name column" do
    assert_nothing_raised { Item.left_joins(:image_attachment).to_a }
    assert_nothing_raised { Item.joins(:menus).to_a }
  end

  test "Item.pay_it_forward" do
    assert_equal items(:pay_it_forward), Item.pay_it_forward
  end

  test "image_path when no image attached" do
    assert_nil items(:classic).image_path
  end

  test "image_path is the blob for a photo" do
    item = items(:classic)
    item.image.attach(io: file_fixture("bread-corn.jpg").open, filename: "bread-corn.jpg", content_type: "image/jpeg")

    assert_match %r{/rails/active_storage/blobs/redirect/.+/classic\.jpg\z}, item.image_path
  end

  # Kyle: members shouldn't see "/pizza-imagev23.png" in an image URL
  test "an attached image is named after the item, not the uploaded file" do
    item = items(:plain_red)
    item.image.attach(io: file_fixture("pizza-imagev23.png").open, filename: "pizza-imagev23.PNG", content_type: "image/png")

    assert_equal "plain-red-pizza.png", item.reload.image.filename.to_s
    [ item.image_path, item.photo_path ].each do |path|
      assert_match %r{/plain-red-pizza\.png\z}, path
      refute_includes path, "imagev23"
    end

    item.update!(name: "Red Pie")
    assert_equal "plain-red-pizza.png", item.reload.image.filename.to_s, "renaming the item leaves the photo's name"
  end

  test "an already-uploaded blob attached by signed id is renamed too" do
    blob = ActiveStorage::Blob.create_and_upload!(io: file_fixture("pizza.jpg").open, filename: "IMG_4411.jpg")
    item = items(:plain_red)
    item.update!(image: blob.signed_id)
    assert_equal "plain-red-pizza.jpg", blob.reload.filename.to_s
  end

  test "image_filename" do
    assert_equal "plain-red-pizza.jpg", Item.image_filename("Plain Red Pizza", "JPG")
    assert_equal "sweet-spicy-pizza.png", Item.image_filename("Sweet & Spicy Pizza", "png")
    assert_equal "item.webp", Item.image_filename("???", "webp")
    assert_equal "classic", Item.image_filename("Classic", "")
  end

  # Item 132 (a letterpress print) was uploaded as a PDF, and the menu's <img>
  # can't show a PDF, so a PDF gets a rendered preview of its first page.
  test "image_path is a rendered preview for a PDF" do
    item = items(:classic)
    item.image.attach(io: file_fixture("letterpress.pdf").open, filename: "letterpress.pdf", content_type: "application/pdf")

    assert_match %r{/rails/active_storage/representations/redirect/}, item.image_path
    preview = item.image.representation(Item::MENU_IMAGE_SIZE).processed
    assert preview.image.blob.image?
  end

  # Admin thumbnails only render a variant URL; the resize runs on first request.
  # Processing one here catches a missing ruby-vips gem or libvips library.
  test "image variant processes" do
    item = items(:classic)
    item.image.attach(io: file_fixture("bread-corn.jpg").open, filename: "bread-corn.jpg", content_type: "image/jpeg")

    variant = item.image.variant(resize_to_limit: [ 100, 100 ]).processed

    width, height = variant.image.blob.open { |f| Vips::Image.new_from_file(f.path).then { |img| [ img.width, img.height ] } }
    assert_operator [ width, height ].max, :<=, 100
  end

  test "archive and unarchive" do
    item = items(:classic)
    refute item.archived?

    item.archive!
    assert item.archived?
    assert item.archived_at.present?

    item.unarchive!
    refute item.archived?
    assert_nil item.archived_at
  end

  test "active and archived scopes" do
    item = items(:classic)
    assert_includes Item.active, item

    item.archive!
    refute_includes Item.active, item
    assert_includes Item.archived, item
  end

  test "deletable? when item has no orders or menus" do
    item = Item.create!(name: "Ephemeral Bread", credits: 1)
    assert item.deletable?
  end

  test "deletable? when item has orders" do
    refute items(:classic).deletable?, "classic has order_items"
  end

  test "cannot destroy an item with order history" do
    item = items(:classic)

    refute item.destroy, "destroy should fail for an item with order_items"
    assert Item.exists?(item.id)
  end
end
