require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "maya's password is wine" do
    maya = users(:maya)
    assert maya.valid_password?("wine")
    refute maya.valid_password?("not-wine")
    assert maya.is_admin
  end

  test "previewing_marketing? requires both admin and the preview flag" do
    kyle = users(:kyle)
    refute kyle.previewing_marketing?, "admin without the flag"
    kyle.preview_marketing = true
    assert kyle.previewing_marketing?

    ljf = users(:ljf)
    ljf.preview_marketing = true
    refute ljf.previewing_marketing?, "the flag does nothing for a non-admin"
  end

  test "toggling the preview flag does not create a PaperTrail version" do
    kyle = users(:kyle)
    assert_no_difference -> { kyle.versions.count } do
      kyle.update!(preview_marketing: true)
    end
  end

  test "credits remaining" do
    assert_equal(-2, users(:ljf).credits)
    assert_equal 20, users(:kyle).credits

    # buy a multi-credit item
    menu = menus(:week1)
    order = users(:kyle).orders.create!(menu: menu)
    item = Item.create!(name: "multi-credit item", credits: 6)
    pickup_day =  menu.pickup_days.first
    order.order_items.create!(item: item, pickup_day: pickup_day)
    assert_equal 20 - item.credits, users(:kyle).credits
  end

  test "credit balance is unaffected by later item credit changes" do
    assert_equal 20, users(:kyle).credits

    items(:pumpkin).update!(credits: 99)

    assert_equal 20, users(:kyle).credits
  end

  test "credit_ledger walks purchases and credit orders oldest first with a running balance" do
    kyle = users(:kyle)
    credit_items(:kyle).update_columns(created_at: 30.days.ago)
    orders(:kyle_week1).update_columns(created_at: 20.days.ago)
    orders(:kyle_week2).update_columns(created_at: 10.days.ago)

    ledger = kyle.credit_ledger

    assert_equal [ 26, -1, -2 ], ledger.first(3).map(&:change)
    assert_equal [ 26, 25, 23 ], ledger.first(3).map(&:balance)
    assert_equal credit_items(:kyle), ledger.first.source
    assert_equal orders(:kyle_week1), ledger.second.source
    assert_equal kyle.credits, ledger.last.balance
  end

  test "credit_ledger leaves out orders paid through Stripe" do
    kyle = users(:kyle)
    orders(:kyle_week1).update!(stripe_charge_id: "ch_test", stripe_charge_amount: 5)

    ledger = kyle.credit_ledger

    assert_not_includes ledger.map(&:source), orders(:kyle_week1)
    assert_equal kyle.credits, ledger.last.balance
  end

  # A $0 pay-what-you-can order has an amount (0) but no Stripe charge. It is a
  # marketplace order everywhere else, so it must not spend credits either.
  test "a $0 marketplace order uses no credits and stays out of the credit_ledger" do
    kyle = users(:kyle)
    balance = kyle.credits
    orders(:kyle_week1).update!(**StripeCheckout::Payment.free.record_attrs)

    assert_includes Order.marketplace, orders(:kyle_week1)
    assert_equal balance + orders(:kyle_week1).credits, kyle.credits
    assert_not_includes kyle.credit_ledger.map(&:source), orders(:kyle_week1)
    assert_equal kyle.credits, kyle.credit_ledger.last.balance
  end

  # error_events #2740, #2742: a 2020 credit item with a NULL quantity crashed the admin user page
  test "credit_ledger counts a credit item with no quantity as zero, like the credits SQL" do
    kyle = users(:kyle)
    credit_items(:kyle).update_columns(quantity: nil)

    ledger = kyle.credit_ledger

    assert_equal 0, ledger.find { |e| e.source == credit_items(:kyle) }.change
    assert_equal kyle.credits, ledger.last.balance
  end

  test "credit_ledger says who created each entry, or nil when whodunnit isn't a user" do
    adrian = users(:adrian)
    by_russell = PaperTrail.request(whodunnit: users(:russell).id.to_s) { adrian.credit_items.create!(quantity: -2) }
    by_console = PaperTrail.request(whodunnit: "kyle@console") { adrian.credit_items.create!(quantity: 3) }

    ledger = adrian.credit_ledger

    assert_equal users(:russell), ledger.find { |e| e.source == by_russell }.by
    assert_nil ledger.find { |e| e.source == by_console }.by
  end

  test "receive_weekly_menu" do
    refute users(:maya).receive_weekly_menu?
    assert users(:kyle).receive_weekly_menu?
  end

  test "credit go down with items" do
    menu = menus(:week2)
    menu.make_current!
    pickup_day = menu.pickup_days.first
    kyle = users(:kyle)
    assert_difference "kyle.credits", -1, "added an item" do
      current_order_of(kyle).order_items.create!(item: items(:classic), pickup_day: pickup_day)
    end
  end

  test "credits dont change if we pay for order seperately" do
    menu = menus(:week2)
    menu.make_current!
    pickup_day = menu.pickup_days.first
    kyle = users(:kyle)
    order = current_order_of(kyle)
    # a paid order records the charge and its amount together (StripeCheckout::Payment)
    order.update!(stripe_charge_id: "fake-value", stripe_charge_amount: 11)
    assert_difference "kyle.credits", 0, "added an item" do
      order.order_items.create!(item: items(:classic), pickup_day: pickup_day)
    end
  end

  test "current order" do
    menus(:week2).make_current!
    assert_nil current_order_of(users(:ljf)), "shouldnt have an order"
    assert_equal orders(:kyle_week2), current_order_of(users(:kyle)), "has already ordered"
  end

  test "blank name" do
    email = "someone@bread.com"
    user = User.create!(email: email, password: "sadfsfsdf")
    assert_equal email, user.name, "email is fallback for name"
  end

  test "owners" do
    assert_equal 2, User.owners.count
  end

  test "receive_weekly_menu scope" do
    assert_equal 4, User.receive_weekly_menu.count, "kf, adrian, ljf, jess"
    User.all.update_all(receive_weekly_menu: false)
    assert_equal 0, User.receive_weekly_menu.count
  end

  test "receive_havent_ordered_reminder scope gated by receive_weekly_menu" do
    count = User.receive_havent_ordered_reminder.count
    assert count > 0, "some users should receive reminders"

    # turning off weekly menu should also exclude from havent_ordered reminder
    User.all.update_all(receive_weekly_menu: false)
    assert_equal 0, User.receive_havent_ordered_reminder.count
  end

  test "receive_havent_ordered_reminder scope respects its own flag" do
    User.where(receive_weekly_menu: true).update_all(receive_havent_ordered_reminder: false)
    assert_equal 0, User.receive_havent_ordered_reminder.count
  end

  test "receive_day_of_reminder scope" do
    count = User.receive_day_of_reminder.count
    assert count > 0
    User.all.update_all(receive_day_of_reminder: false)
    assert_equal 0, User.receive_day_of_reminder.count
  end

  test "order for menu" do
    menu = menus(:week2)

    refute_nil users(:kyle).order_for_menu(menu), "customer has order"

    assert_nil users(:maya).order_for_menu(menu), "owner doesn't have order"

    recent_order = menu.orders.create!(user: users(:kyle))
    assert_equal 2, users(:kyle).orders.where(menu: menu).count
    refute_nil users(:kyle).order_for_menu(menu), "if two, finds one"
    assert_equal recent_order.id, users(:kyle).order_for_menu(menu).id
  end

  test "email normalized" do
    email = "someone@bread.com"
    user = User.create!(email: "   #{email.upcase}   ", password: "sadfsfsdf")
    assert_equal email, user.email
  end

  test "email_list" do
    assert_equal "laura@example.com", users(:ljf).email_list
    assert_equal "kyle.p.fritz@gmail.com, meg@example.com", users(:kyle).email_list
    assert_equal "jess@example.com", users(:jess).email_list
  end

  test "a user with no email is invalid rather than raising" do
    user = User.new(first_name: "No", last_name: "Email", email: nil)
    refute user.valid?
    assert user.errors[:email].any?
  end
end
