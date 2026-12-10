require "test_helper"
require Rails.root.join("db/migrate/20261210130000_rename_item_image_filenames")

# Existing item images get neutral names (plain-red-pizza.jpg), so the
# uploaded file's name never shows in an image URL.
class RenameItemImageFilenamesTest < ActiveSupport::TestCase
  def run_migration
    ActiveRecord::Migration.suppress_messages { RenameItemImageFilenames.new.up }
  end

  test "renames item image blobs after their items and leaves other blobs alone" do
    plain = items(:plain_red)
    classic = items(:classic)
    plain.image.attach(io: file_fixture("pizza.jpg").open, filename: "x.jpg", content_type: "image/jpeg")
    classic.image.attach(io: file_fixture("bread-corn.jpg").open, filename: "x.jpg", content_type: "image/jpeg")
    # names as they were before Item named its images
    plain.image.blob.update_column(:filename, "pizza-imagev23.JPG")
    classic.image.blob.update_column(:filename, "IMG_0042.jpeg")
    other = ActiveStorage::Blob.create_and_upload!(io: file_fixture("pizza.jpg").open, filename: "not-an-item.jpg")

    run_migration

    assert_equal "plain-red-pizza.jpg", plain.image.blob.reload.filename.to_s
    assert_equal "classic.jpeg", classic.image.blob.reload.filename.to_s
    assert_equal "not-an-item.jpg", other.reload.filename.to_s

    assert_no_changes -> { ActiveStorage::Blob.order(:id).pluck(:filename) } do
      run_migration
    end
  end

  test "does nothing when no item has an image" do
    assert_nothing_raised { run_migration }
  end
end
