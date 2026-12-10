require "test_helper"

class VersionPrunerTest < ActiveSupport::TestCase
  setup do
    PaperTrail::Version.delete_all
    @user = users(:adrian)
    @order = orders(:kyle_week1)
  end

  test "deletes noise, keeps real history, and scrubs secrets from user versions" do
    t = Time.utc(2024, 5, 1, 12)
    user_create = version("User", @user.id, "create", changes: { "email" => [ nil, "a@example.com" ], "encrypted_password" => [ nil, "$2a$12$hash" ] })
    sign_in = version("User", @user.id, "update", object: user_snapshot, changes: { "sign_in_count" => [ 1, 2 ], "current_sign_in_ip" => [ nil, IPAddr.new("203.0.113.7") ], "updated_at" => [ t, t ] })
    real_edit = version("User", @user.id, "update", object: user_snapshot, changes: { "receive_weekly_menu" => [ false, true ], "updated_at" => [ t, t ] })
    order_create = version("Order", @order.id, "create", changes: { "menu_id" => [ nil, 1 ] }, whodunnit: @user.id.to_s)
    stripe = version("Order", @order.id, "update", object: { "id" => @order.id }, changes: { "stripe_charge_id" => [ nil, "ch_1" ], "updated_at" => [ t, t ] })
    order_edit = version("Order", @order.id, "update", object: { "id" => @order.id }, changes: { "comments" => [ nil, "porch" ] })
    line_item_create = version("OrderItem", 1, "create", changes: { "order_id" => [ nil, @order.id ] })
    backfill = version("OrderItem", 1, "update", object: { "id" => 1 }, changes: { "pickup_day_id" => [ nil, 3 ], "updated_at" => [ t, t ] },
                                                 created_at: Time.zone.parse("2021-03-13 10:00"))
    later_move = version("OrderItem", 1, "update", object: { "id" => 1 }, changes: { "pickup_day_id" => [ 3, 4 ] })

    pruner = VersionPruner.new(log: ->(_) { })
    plan = pruner.plan
    assert_equal 1, plan.create_noise
    assert_equal [ sign_in.id ], plan.user_noise
    assert_equal [ stripe.id ], plan.order_noise
    assert_equal [ backfill.id ], plan.backfill_noise
    assert_equal 3, plan.user_scrub

    pruner.apply!

    assert_equal [ user_create, real_edit, order_create, order_edit, later_move ].map(&:id).sort, PaperTrail::Version.pluck(:id).sort
    refute PaperTrail::Version.exists?(line_item_create.id)

    user_create.reload
    assert_equal({ "email" => [ nil, "a@example.com" ] }, YAML.unsafe_load(user_create.object_changes))
    snapshot = YAML.unsafe_load(real_edit.reload.object)
    assert_equal "Adrian", snapshot["first_name"]
    VersionPolicy::USER_SKIP.each { |field| refute snapshot.key?(field), "kept #{field}" }
    assert_equal @user.id.to_s, order_create.reload.whodunnit
  end

  test "a second run finds nothing to do" do
    version("User", @user.id, "update", object: user_snapshot, changes: { "sign_in_count" => [ 1, 2 ] })
    pruner = VersionPruner.new(log: ->(_) { })
    pruner.apply!

    plan = pruner.plan
    assert_equal 0, plan.delete_count
    assert_equal 0, plan.user_scrub
  end

  private

  def user_snapshot
    { "id" => @user.id, "first_name" => "Adrian", "encrypted_password" => "$2a$12$hash", "last_sign_in_ip" => IPAddr.new("198.51.100.4"),
      "current_sign_in_at" => Time.utc(2024, 5, 1), "sign_in_count" => 1 }
  end

  # Inserted directly, as rows recorded before VersionPolicy would look.
  def version(item_type, item_id, event, changes:, object: nil, whodunnit: nil, created_at: Time.zone.parse("2024-05-01 12:00"))
    PaperTrail::Version.create!(item_type: item_type, item_id: item_id, event: event, whodunnit: whodunnit, created_at: created_at,
                                object: object && YAML.dump(object), object_changes: YAML.dump(changes))
  end
end
