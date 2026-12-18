require "test_helper"

# Advanced → Contact Messages: the contact form's spam waits under "Spam",
# unemailed, until staff send it on with "Not spam".
class AdminContactMessagesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper

  setup { sign_in users(:russell) }

  test "the inbox shows real messages and the spam view shows what was flagged" do
    get "/admin/contact_messages"
    assert_response :success
    assert_match "Pat Baker", response.body
    assert_no_match "Sam Leads", response.body

    get "/admin/contact_messages", params: { scope: "spam" }
    assert_response :success
    assert_match "Sam Leads", response.body
    assert_select "[data-whats-new=contact-spam]", text: "Sales pitch (99%)"
  end

  test "a spam message's page says why, and Not spam emails it to the bakery" do
    msg = contact_messages(:pitch)
    get "/admin/contact_messages/#{msg.id}"
    assert_response :success
    assert_select "a[href=?]", "/admin/contact_messages/#{msg.id}/not_spam", text: /Not spam/
    assert_match "Sales pitch (99%)", response.body

    assert_emails(1) { post "/admin/contact_messages/#{msg.id}/not_spam" }
    assert_redirected_to "/admin/contact_messages/#{msg.id}"
    msg.reload
    assert_not msg.spam?
    assert msg.notified_at.present?

    # Pressing it again doesn't send a second email.
    assert_emails(0) { post "/admin/contact_messages/#{msg.id}/not_spam" }
  end

  test "Mark as spam moves a message out of the inbox" do
    msg = contact_messages(:question)
    post "/admin/contact_messages/#{msg.id}/mark_spam"

    assert_redirected_to "/admin/contact_messages"
    assert msg.reload.spam?
    assert_includes msg.spam_reasons, "staff"
  end
end
