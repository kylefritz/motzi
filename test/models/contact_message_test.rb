require "test_helper"

class ContactMessageTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  test "valid with name, email, message" do
    msg = ContactMessage.new(name: "Maya", email: "maya@example.com", message: "Hello")
    assert msg.valid?
  end

  test "invalid without name" do
    msg = ContactMessage.new(email: "x@y.com", message: "hi")
    assert_not msg.valid?
    assert_includes msg.errors[:name], "can't be blank"
  end

  test "invalid without email" do
    msg = ContactMessage.new(name: "X", message: "hi")
    assert_not msg.valid?
    assert_includes msg.errors[:email], "can't be blank"
  end

  test "invalid with malformed email" do
    msg = ContactMessage.new(name: "X", email: "not-an-email", message: "hi")
    assert_not msg.valid?
    assert_includes msg.errors[:email], "is invalid"
  end

  test "invalid without message" do
    msg = ContactMessage.new(name: "X", email: "x@y.com")
    assert_not msg.valid?
    assert_includes msg.errors[:message], "can't be blank"
  end

  test "phone is optional" do
    msg = ContactMessage.new(name: "X", email: "x@y.com", message: "hi")
    assert msg.valid?
  end

  test "valid without ip and user_agent" do
    msg = ContactMessage.new(name: "X", email: "x@y.com", message: "hi", ip: nil, user_agent: nil)
    assert msg.valid?
  end

  test "real phone numbers, written any way, pass" do
    [ "4105550123", "410-555-0123", "(410) 555-0123", "410 555 0123", "1-410-555-0123",
      "+1 410 555 0123", "14105550123", "+41 76 451 37 41", "+44 20 7946 0958" ].each do |phone|
      assert ContactMessage.plausible_phone?(phone), "#{phone} should pass"
    end
  end

  # The shapes form-filling bots sent through the old form.
  test "bot phone numbers fail" do
    [ "61845788", "541137111", "1000000000", "+79990000000", "0105550123", "4101550123",
      "555", "4105550123999", "+12" ].each do |phone|
      assert_not ContactMessage.plausible_phone?(phone), "#{phone} should fail"
    end
  end

  test "a bogus phone is a form error the sender can fix" do
    msg = ContactMessage.new(name: "X", email: "x@y.com", message: "hi", phone: "541137111")
    assert_not msg.valid?
    assert_includes msg.errors[:phone], "doesn't look like a phone number"
  end

  test "the form's started-at stamp round-trips and refuses tampering" do
    now = Time.zone.local(2026, 12, 18, 9, 0, 0)
    token = ContactMessage.form_started_token(now)

    assert_equal now, ContactMessage.form_started_at(token)
    assert_nil ContactMessage.form_started_at(token.reverse)
    assert_nil ContactMessage.form_started_at(nil)
  end

  test "spam_label names each reason, with Clef's score for a pitch" do
    assert_equal "Sales pitch (99%)", contact_messages(:pitch).spam_label

    msg = ContactMessage.new(spam: true, spam_reasons: %w[turnstile too_fast])
    assert_equal "Failed Cloudflare's bot check, Sent seconds after the page loaded", msg.spam_label
  end

  test "mark_spam! keeps earlier reasons" do
    msg = contact_messages(:pitch)
    msg.mark_spam!(:staff)
    assert_equal %w[solicitation staff], msg.reload.spam_reasons
    assert msg.spam?
  end

  test "notify_bakery! emails once" do
    msg = ContactMessage.create!(name: "Pat", email: "pat@example.com", message: "hi")

    assert_emails(1) { msg.notify_bakery! }
    assert msg.notified_at.present?
    assert_emails(0) { msg.notify_bakery! }
  end
end
