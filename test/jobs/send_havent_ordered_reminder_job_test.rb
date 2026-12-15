require "test_helper"
require "minitest/mock"

class SendHaventOrderedReminderJobTest < ActiveJob::TestCase
  include ActiveJob::TestHelper

  def setup
    @menu = menus(:week2)
    @menu.make_current!

    # this test thinks it's 19w46
    assert_equal 2, @menu.pickup_days.size, "two pickup days"
    sun, tues = @menu.pickup_days
    sun.update!(
      order_deadline_at: Time.zone.parse("2019-11-10 9:00 PM EST"), # sunday 9p
      pickup_at: Time.zone.parse("2019-11-11 3:00 PM EST"), # monday 3p
    )
    tues.update!(
      order_deadline_at: Time.zone.parse("2019-11-12 9:00 PM EST"), # tues 9p
      pickup_at: Time.zone.parse("2019-11-13 3:00 PM EST"), # wed 3p
    )

    assert_equal 3, Setting.reminder_hours, "reminders should go out between 6-9pm"

    @user_ids = Set[*User.receive_havent_ordered_reminder.pluck(:id)]
    @user_ids_ordered = Set[*Menu.current.orders.pluck(:user_id)]
    @user_ids_to_remind = @user_ids - @user_ids_ordered
    @num_to_remind = @user_ids_to_remind.size
  end

  test "dont send on wrong day of week" do
    refute_reminders_emailed(:mon, "8:00 PM", "dont send on mon")
    refute_reminders_emailed(:wed, "8:00 PM", "dont send on wed")
  end

  test "Sends to users who havent ordered, at right time" do
    refute_reminders_emailed(:sun, "5:00 PM", "dont send too early")
    assert_commented do
      assert_reminders_emailed(@num_to_remind, :sun, "7:00 PM", "send on sunday night")
    end
    just_messaged = Set[*Menu.current.messages.where(mailer: "ReminderMailer#havent_ordered_email").pluck(:user_id)]
    assert_equal @user_ids_to_remind, just_messaged, "we sent messages to who we wanted to"
  end

  test "day2 works also" do
    assert_reminders_emailed(@num_to_remind, :tues, "7:00 PM", "send on tuesday night")
    just_messaged = Set[*Menu.current.messages.where(mailer: "ReminderMailer#havent_ordered_email").pluck(:user_id)]
    assert_equal @user_ids_to_remind, just_messaged, "we sent messages to who we wanted to"
  end

  test "Doesnt send to users multiple times on same menu" do
    assert_reminders_emailed(@num_to_remind, :sun, "7:00 PM", "send on sunday night")
    refute_reminders_emailed(:sun, "7:01 PM", "dont send the second time")
  end

  test "respects receive_havent_ordered_reminder preference" do
    # ljf hasn't ordered, so would be reminded. (kyle has an order on this menu
    # and is never reminded, so opting him out proved nothing.)
    assert_includes @user_ids_to_remind, users(:ljf).id
    users(:ljf).update!(receive_havent_ordered_reminder: false)
    assert_commented do
      assert_reminders_emailed(@num_to_remind - 1, :sun, "7:00 PM", "ljf opted out")
    end
  end

  test "receive_havent_ordered_reminder gated by receive_weekly_menu" do
    assert_includes @user_ids_to_remind, users(:ljf).id
    users(:ljf).update!(receive_weekly_menu: false)
    assert_commented do
      assert_reminders_emailed(@num_to_remind - 1, :sun, "7:00 PM", "ljf off weekly menu")
    end
  end

  test "a failed send is reported to error tracking" do
    failing = ->(**_) { raise Net::ReadTimeout, "mail provider timed out" }

    travel_to_day_time(:sun, "7:00 PM") do
      ReminderMailer.stub(:with, failing) do
        report = assert_error_reported(Net::ReadTimeout) { SendHaventOrderedReminderJob.perform_now }
        assert_equal "SendHaventOrderedReminderJob", report.context[:job]
        assert_equal @menu.id, report.context[:menu_id]
        assert_includes @user_ids_to_remind, report.context[:user_id]
        assert report.handled?
      end
    end
  end

  private
  def refute_reminders_emailed(day, time, msg)
    assert_reminders_emailed(0, day, time, msg)
  end

  def assert_reminders_emailed(num_emails, day, time, msg)
    travel_to_day_time(day, time) do
      assert_email_sent(num_emails, msg) do
        SendHaventOrderedReminderJob.perform_now
      end
    end
    if num_emails > 0
      assert_equal "ReminderMailer#havent_ordered_email", Ahoy::Message.last.mailer, "sent by right mailer action"
    end
  end
end
