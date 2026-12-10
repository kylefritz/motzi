require "test_helper"

# Kyle hears about each new request by email (#544)
class ChangeRequestMailerTest < ActionMailer::TestCase
  JPEG = "data:image/jpeg;base64,#{Base64.strict_encode64("\xFF\xD8\xFF\xE0".b + ("x" * 200) + "\xFF\xD9".b)}".freeze

  test "the note, the page link and the admin link, to Kyle alone" do
    request = change_requests(:bigger_search)
    request.update!(link: "https://motzibread.com/admin/users#y=120", pins: [ { "x" => 10, "y" => 20, "label" => "Search box" } ])

    email = ChangeRequestMailer.new_request(request)
    assert_emails(1) { email.deliver_now }
    # exactly Kyle: not his additional email (Meg's), nobody copied
    assert users(:kyle).additional_email.present?
    assert_equal [ User::KYLE_EMAIL ], email.to
    assert_nil email.cc
    assert_nil email.bcc
    assert_match "request ##{request.id}", email.subject
    body = email.body.to_s
    assert_includes body, request.body
    assert_includes body, "https://motzibread.com/admin/users#y=120"
    assert_includes body, "1: Search box"
    assert_includes body, "/admin/change_requests/#{request.id}"
    assert_includes body, "--pr"
    assert_empty email.attachments
  end

  test "the picture is attached" do
    request = change_requests(:bigger_search)
    assert request.attach_picture(JPEG)
    email = ChangeRequestMailer.new_request(request)
    assert_equal [ "request-#{request.id}.jpg" ], email.attachments.map(&:filename)
    assert_equal "image/jpeg", email.attachments.first.mime_type
    assert_includes email.text_part.body.to_s, "Picture: attached"
  end

  test "no recipient when there is no Kyle user" do
    assert_equal User::KYLE_EMAIL, ChangeRequestMailer.recipient
    users(:kyle).update_columns(email: "someone-else@example.com")
    assert_nil ChangeRequestMailer.recipient
  end
end
