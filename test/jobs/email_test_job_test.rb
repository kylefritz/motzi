require "test_helper"

# Admin → Dashboard → "Send test emails": every member email, to Kyle alone.
class EmailTestJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  def setup
    menus(:week2).make_current!
    ActionMailer::Base.deliveries.clear
  end

  test "test sends never cc Kyle's additional email (Meg's)" do
    kyle = users(:kyle)
    assert kyle.additional_email.present?

    EmailTestJob.perform_now

    sent = ActionMailer::Base.deliveries
    assert sent.size >= 2, "expected the menu and reminder emails at least"
    sent.each do |mail|
      assert_equal [ kyle.email ], mail.to, mail.subject
      assert_empty Array(mail.cc), mail.subject
      assert_empty Array(mail.bcc), mail.subject
    end
    assert_equal "meg@example.com", kyle.reload.additional_email, "nothing is saved"
  end
end
