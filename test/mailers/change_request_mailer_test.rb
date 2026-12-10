require "test_helper"

# Kyle hears about each new request by email (#544)
class ChangeRequestMailerTest < ActionMailer::TestCase
  JPEG = "data:image/jpeg;base64,#{Base64.strict_encode64("\xFF\xD8\xFF\xE0".b + ("x" * 200) + "\xFF\xD9".b)}".freeze

  def with_recipient(value)
    before = ENV["CHANGE_REQUEST_EMAIL"]
    ENV["CHANGE_REQUEST_EMAIL"] = value
    yield
  ensure
    ENV["CHANGE_REQUEST_EMAIL"] = before
  end

  test "the note, the page link and the admin link, to the address in CHANGE_REQUEST_EMAIL" do
    request = change_requests(:bigger_search)
    request.update!(link: "https://motzibread.com/admin/users#y=120", pins: [ { "x" => 10, "y" => 20, "label" => "Search box" } ])

    with_recipient("requests@example.com") do
      email = ChangeRequestMailer.new_request(request)
      assert_emails(1) { email.deliver_now }
      assert_equal [ "requests@example.com" ], email.to
      assert_match "request ##{request.id}", email.subject
      body = email.body.to_s
      assert_includes body, request.body
      assert_includes body, "https://motzibread.com/admin/users#y=120"
      assert_includes body, "1: Search box"
      assert_includes body, "/admin/change_requests/#{request.id}"
      assert_includes body, "--pr"
      assert_empty email.attachments
    end
  end

  test "the picture is attached" do
    request = change_requests(:bigger_search)
    assert request.attach_picture(JPEG)
    with_recipient("requests@example.com") do
      email = ChangeRequestMailer.new_request(request)
      assert_equal [ "request-#{request.id}.jpg" ], email.attachments.map(&:filename)
      assert_equal "image/jpeg", email.attachments.first.mime_type
      assert_includes email.text_part.body.to_s, "Picture: attached"
    end
  end

  test "no recipient when the env var is unset or blank" do
    with_recipient(nil) { assert_nil ChangeRequestMailer.recipient }
    with_recipient(" ") { assert_nil ChangeRequestMailer.recipient }
  end
end
