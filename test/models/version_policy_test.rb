require "test_helper"

# What PaperTrail records under VersionPolicy.
class VersionPolicyTest < ActiveSupport::TestCase
  test "signing in doesn't create a user version" do
    user = users(:adrian)
    assert_no_difference -> { user.versions.count } do
      user.update!(sign_in_count: user.sign_in_count + 1, current_sign_in_at: Time.current, last_sign_in_at: 1.day.ago,
                   current_sign_in_ip: "203.0.113.7", last_sign_in_ip: "203.0.113.8")
    end
  end

  test "user versions never hold the password hash or sign-in fields" do
    user = users(:adrian)
    user.update!(first_name: "Adrienne", password: "a-new-password-123")
    version = user.versions.last

    snapshot = YAML.unsafe_load(version.object)
    changes = YAML.unsafe_load(version.object_changes)
    assert_equal "Adrienne", changes["first_name"].last
    (VersionPolicy::USER_SKIP).each do |field|
      refute snapshot.key?(field), "snapshot holds #{field}"
      refute changes.key?(field), "changes hold #{field}"
    end
  end

  test "real profile edits are still versioned" do
    user = users(:adrian)
    assert_difference -> { user.versions.count }, 1 do
      user.update!(receive_weekly_menu: !user.receive_weekly_menu)
    end
  end

  test "saving the Stripe charge doesn't create an order version, other edits do" do
    order = orders(:kyle_week1)
    assert_no_difference -> { order.versions.count } do
      order.update!(stripe_charge_id: "ch_test", stripe_receipt_url: "https://pay.example/r", stripe_charge_amount: 12)
    end
    assert_difference -> { order.versions.count }, 1 do
      order.update!(comments: "Leave it on the porch")
    end
  end

  test "line items record edits and deletes, not creation" do
    order = orders(:kyle_week1)
    item = order.order_items.first
    assert_no_difference -> { PaperTrail::Version.where(item_type: "OrderItem", event: "create").count } do
      order.order_items.create!(item: item.item, pickup_day: item.pickup_day, price: item.price, credits: item.credits)
    end
    assert_difference -> { PaperTrail::Version.where(item_type: "OrderItem", item_id: item.id).count }, 2 do
      item.update!(pickup_day: item.pickup_day) # no change: no version
      item.update!(quantity: item.quantity.to_i + 1)
      item.destroy!
    end
  end

  test "orders and credit items still record who created them" do
    PaperTrail.request(whodunnit: users(:russell).id.to_s) do
      credit = users(:adrian).credit_items.create!(quantity: 4)
      assert_equal users(:russell).id.to_s, credit.versions.find_by(event: "create").whodunnit
    end
  end
end
