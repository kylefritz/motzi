require "test_helper"

class ReminderMailerTest < ActionMailer::TestCase
  include DeadlineHelper
  def setup
    @user = users(:ljf)
    @menu = menus(:week2)
    @pickup_day = @menu.pickup_days.first
  end

  test "day_of email with order" do
    @user = users(:kyle)
    @order = @user.order_for_menu(@menu)
    refute_nil @order
    @email = ReminderMailer.with(user: @user, menu: @menu, pickup_day: @pickup_day, order_items: @order.order_items).day_of_email
    assert_emails(1) { @email.deliver_now }

    assert_equal [ @user.email ], @email.to
    assert_equal "Pick up #{Setting.shop.name} today!", @email.subject
    assert_includes @email.text_part.body.to_s, "Reminder to come grab your order today"
    assert_includes @email.html_part.body.to_s, "Your order is ready", "html headline"
    assert_in_email "Rye Five", "item"
    assert_in_email "Donuts", "add-on"
    assert_in_email "Bread is at the shop now!", "day of note"
    assert_includes @email.html_part.body.to_s, "credits remaining", "includes credits in html"
    assert_includes @email.text_part.body.to_s, "credits remaining", "includes credits in text"

    assert_day_of_email_recorded
  end

  # #608: "Can't make it today?" links to a page that moves the pickup
  test "day_of email offers the next pickup day" do
    @user = users(:kyle)
    @order = @user.order_for_menu(@menu)
    @email = ReminderMailer.with(user: @user, menu: @menu, pickup_day: @pickup_day, order_items: @order.order_items).day_of_email
    @email.deliver_now

    assert_in_email "Pick up Sat 1/12 instead"
    url = @email.text_part.body.to_s[%r{http\S+/pickup/move\?token=\S+}]
    assert url, "text part has the move link"
    token = Rack::Utils.parse_query(URI(url).query)["token"]
    travel_to @pickup_day.pickup_at do
      move = PickupMove.from_token(token)
      assert_equal @user, move.user
      assert_equal @pickup_day.pickup_at.to_date, move.date
    end
  end

  test "day_of email on the last pickup day of the week has no move link" do
    @user = users(:ljf)
    menu = menus(:week1)
    sat = pickup_days(:w1_d2_sat)
    email = ReminderMailer.with(user: @user, menu: menu, pickup_day: sat, order_items: [ order_items(:ljf_w1_classic_day2) ]).day_of_email
    email.deliver_now

    assert_not_includes email.text_part.body.to_s, "pickup/move"
    assert_not_includes email.html_part.body.to_s, "Can't make it today"
  end

  test "day_of email without credits" do
    @user = users(:kyle)
    # Zero out kyle's credits so the email won't show "credits remaining"
    @user.credit_items.destroy_all
    assert @user.credits <= 0, "no credits"
    @order = @user.order_for_menu(@menu)

    @email = ReminderMailer.with(user: @user, menu: @menu, pickup_day: @pickup_day, order_items: @order.order_items).day_of_email
    assert_emails(1) { @email.deliver_now }

    refute_in_email "credits remaining", "doesnt show credits"

    assert_day_of_email_recorded
  end

  test "havent_ordered email" do
    @email = ReminderMailer.with(user: @user, menu: @menu).havent_ordered_email
    assert_emails(1) { @email.deliver_now }

    assert_equal [ @user.email ], @email.to
    assert_includes @email.subject, "Make your selection soon"
    assert_in_email @menu.name
    assert_includes @email.text_part.body.to_s, ordering_deadline_text(@menu), "text has deadline"
    assert_includes @email.html_part.body.to_s, "order by", "html has deadline"
  end

  test "credit_balance_email with plenty of credits links to their menu" do
    set_balance(@user, 10)
    @email = ReminderMailer.with(user: @user).credit_balance_email
    assert_emails(1) { @email.deliver_now }

    assert_equal [ @user.email ], @email.to
    assert_equal "You have 10 credits at #{Setting.shop.name}", @email.subject
    assert_in_email "You have 10 credits with us."
    # (the html link goes through ahoy's click tracking, so it's escaped there)
    assert_includes @email.text_part.body.to_s, "/menu?uid=#{@user.hashid}"
    refute_in_email "Buy credits"
    assert @user.messages.find_by(mailer: "ReminderMailer#credit_balance_email"), "email recorded"
  end

  test "credit_balance_email when low says how to buy more" do
    set_balance(@user, 2)
    @email = ReminderMailer.with(user: @user).credit_balance_email
    @email.deliver_now

    assert_in_email "You have 2 credits with us."
    assert_in_email "running low"
    assert_in_email "Buy credits"
  end

  test "credit_balance_email when out" do
    set_balance(@user, 0)
    @email = ReminderMailer.with(user: @user).credit_balance_email
    @email.deliver_now

    assert_equal "You're out of credits at #{Setting.shop.name}", @email.subject
    assert_in_email "out of credits"
    assert_in_email "Buy credits"
  end

  private

  def set_balance(user, credits)
    diff = credits - user.credits.to_i
    user.credit_items.create!(quantity: diff, memo: "test") unless diff.zero?
    assert_equal credits, user.credits.to_i
  end

  def assert_in_email(substring, msg = nil)
    assert_includes @email.html_part.body.to_s, substring, msg
    assert_includes @email.text_part.body.to_s, substring, msg
  end

  def refute_in_email(substring, msg = nil)
    refute_includes @email.html_part.body.to_s, substring, msg
    refute_includes @email.text_part.body.to_s, substring, msg
  end

  def assert_day_of_email_recorded
    assert @menu.messages.find_by(mailer: "ReminderMailer#day_of_email", pickup_day: @pickup_day), "email recorded"
  end
end
