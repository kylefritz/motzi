require "test_helper"
require "minitest/mock"
require "https_mail_delivery"

# Regression for the Railway cutover: every message timed out on SMTP connect
# (error_events #4097, #4098, #4099, #4100) because Railway blocks outbound SMTP.
class HttpsMailDeliveryTest < ActiveSupport::TestCase
  SENDGRID = "https://api.sendgrid.com/v3/mail/send".freeze
  CLOUDFLARE = "https://api.cloudflare.com/client/v4/accounts/acct123/email/sending/send_raw".freeze
  RESEND = "https://api.resend.com/emails".freeze
  SETTINGS = { primary: :sendgrid, sendgrid_api_key: "SG.test", cloudflare_api_token: "cf-token",
               cloudflare_account_id: "acct123" }.freeze

  setup do
    @mail = Mail.new do
      from "Motzi <no-reply@motzibread.com>"
      to "Member One <member@example.com>"
      cc "member@example.com, partner@example.com"
      reply_to "hello@motzibread.com"
      subject "Your order"
      message_id "analysis-42@motzibread.com"
      text_part { body "plain hi" }
      html_part do
        content_type "text/html; charset=UTF-8"
        body "<p>hi</p>"
      end
    end
    @mail["List-Unsubscribe"] = "<https://motzibread.com/unsubscribe/x>"
  end

  def deliver(settings = SETTINGS)
    HttpsMailDelivery.new(settings).deliver!(@mail)
  end

  test "sends through SendGrid's API with the message translated to JSON" do
    stub = stub_request(:post, SENDGRID).with(headers: { "Authorization" => "Bearer SG.test" }).to_return(status: 202)

    deliver

    assert_requested stub
    body = nil
    assert_requested(:post, SENDGRID) { |req| body = JSON.parse(req.body) }
    p = body["personalizations"].sole
    assert_equal [ { "email" => "member@example.com", "name" => "Member One" } ], p["to"]
    assert_equal [ { "email" => "partner@example.com" } ], p["cc"], "cc drops an address already in to (SendGrid rejects duplicates)"
    assert_equal({ "email" => "no-reply@motzibread.com", "name" => "Motzi" }, body["from"])
    assert_equal({ "email" => "hello@motzibread.com" }, body["reply_to"])
    assert_equal "Your order", body["subject"]
    assert_equal [ "text/plain", "text/html" ], body["content"].map { |c| c["type"] }
    assert_equal "<analysis-42@motzibread.com>", body["headers"]["Message-ID"], "reply-ingress matches on this"
    assert_equal "<https://motzibread.com/unsubscribe/x>", body["headers"]["List-Unsubscribe"]
    assert_not body["headers"].key?("Subject")
    assert_not_requested :post, CLOUDFLARE
  end

  test "falls back to Cloudflare send_raw with the exact MIME message, and reports it" do
    stub_request(:post, SENDGRID).to_return(status: 401, body: "unauthorized")
    stub_request(:post, CLOUDFLARE).with(headers: { "Authorization" => "Bearer cf-token" }).to_return(status: 200)
    reported = []

    Rails.error.stub(:report, ->(error, **opts) { reported << [ error, opts ] }) { deliver }

    assert_requested(:post, CLOUDFLARE) do |req|
      body = JSON.parse(req.body)
      assert_equal "no-reply@motzibread.com", body["from"]
      assert_equal %w[member@example.com partner@example.com], body["recipients"].sort
      assert_includes body["mime_message"], "Message-ID: <analysis-42@motzibread.com>"
    end
    error, opts = reported.sole
    assert_kind_of HttpsMailDelivery::Error, error
    assert_equal :warning, opts[:severity]
  end

  test "fails over on network errors" do
    stub_request(:post, SENDGRID).to_timeout
    stub_request(:post, CLOUDFLARE).to_return(status: 200)

    Rails.error.stub(:report, ->(*, **) { }) { deliver }

    assert_requested :post, CLOUDFLARE
  end

  test "raises the backup's error when both fail, so the mail job retries" do
    stub_request(:post, SENDGRID).to_return(status: 500)
    stub_request(:post, CLOUDFLARE).to_return(status: 429, body: "rate limited")

    Rails.error.stub(:report, ->(*, **) { }) do
      error = assert_raises(HttpsMailDelivery::Error) { deliver }
      assert_match "Cloudflare returned 429", error.message
    end
  end

  test "MAIL_PRIMARY=cloudflare sends through Cloudflare first" do
    stub_request(:post, CLOUDFLARE).to_return(status: 200)

    deliver(SETTINGS.merge(primary: :cloudflare))

    assert_not_requested :post, SENDGRID
  end

  # Cloudflare's REST API answers 429 once the account's daily sending quota
  # is used up (and for burst throttling): the message must go out via SendGrid.
  test "with Cloudflare primary, a 429 over the daily quota sends through SendGrid" do
    stub_request(:post, CLOUDFLARE).to_return(
      status: 429, body: { success: false, errors: [ { code: 10004, message: "email.sending.error.throttled" } ] }.to_json
    )
    stub_request(:post, SENDGRID).to_return(status: 202)
    reported = []

    Rails.error.stub(:report, ->(error, **opts) { reported << [ error, opts ] }) do
      deliver(SETTINGS.merge(primary: :cloudflare))
    end

    assert_requested :post, SENDGRID
    error, opts = reported.sole
    assert_match "Cloudflare returned 429", error.message
    assert_equal :cloudflare, opts[:context][:primary]
    assert_equal :sendgrid, opts[:context][:backup]
  end

  test "records the provider that took the message on the mail" do
    stub_request(:post, SENDGRID).to_return(status: 202)
    deliver
    assert_equal "sendgrid", @mail.delivery_provider

    stub_request(:post, SENDGRID).to_return(status: 500)
    stub_request(:post, CLOUDFLARE).to_return(status: 200)
    Rails.error.stub(:report, ->(*, **) { }) { deliver }
    assert_equal "cloudflare", @mail.delivery_provider, "the backup that actually sent it"
  end

  test "a tracked email saves the sending provider on its ahoy message" do
    ActionMailer::Base.add_delivery_method :https_api_test, HttpsMailDelivery, **SETTINGS
    previous = ConfirmationMailer.delivery_method
    ConfirmationMailer.delivery_method = :https_api_test
    stub_request(:post, SENDGRID).to_return(status: 500)
    stub_request(:post, CLOUDFLARE).to_return(status: 200)

    Rails.error.stub(:report, ->(*, **) { }) do
      ConfirmationMailer.with(order: orders(:kyle_week1)).order_email.deliver_now
    end

    assert Ahoy::Message.last.sent_via_cloudflare?
  ensure
    ConfirmationMailer.delivery_method = previous
  end

  test "an email sent without a provider (dev, test) leaves it unknown" do
    ConfirmationMailer.with(order: orders(:kyle_week1)).order_email.deliver_now

    assert_nil Ahoy::Message.last.provider
  end

  test "works with only one provider configured, and raises without a backup" do
    stub_request(:post, CLOUDFLARE).to_return(status: 200)
    deliver(SETTINGS.merge(sendgrid_api_key: nil))
    assert_requested :post, CLOUDFLARE

    stub_request(:post, SENDGRID).to_return(status: 500)
    assert_raises(HttpsMailDelivery::Error) { deliver(SETTINGS.merge(cloudflare_account_id: nil)) }
  end

  test "a single-part html message becomes html content" do
    mail = Mail.new(from: "a@motzibread.com", to: "b@example.com", subject: "s", body: "<b>x</b>", content_type: "text/html")

    assert_equal [ { type: "text/html", value: "<b>x</b>" } ], HttpsMailDelivery.sendgrid_payload(mail)[:content]
  end

  # production.rb turns deliveries on with this. It used to check
  # SENDGRID_USERNAME alone, so the Cloudflare backup on its own sent nothing.
  test "any_provider? is true when either provider alone is configured" do
    assert HttpsMailDelivery.any_provider?("SENDGRID_USERNAME" => "apikey", "SENDGRID_PASSWORD" => "SG.x")
    assert HttpsMailDelivery.any_provider?("SENDGRID_PASSWORD" => "SG.x")
    assert HttpsMailDelivery.any_provider?("CLOUDFLARE_EMAIL_TOKEN" => "cf", "CLOUDFLARE_ACCOUNT_ID" => "acct")
    assert_not HttpsMailDelivery.any_provider?("CLOUDFLARE_EMAIL_TOKEN" => "cf")
    assert_not HttpsMailDelivery.any_provider?("SENDGRID_USERNAME" => "apikey")
    assert_not HttpsMailDelivery.any_provider?({})
  end

  test "settings_from_env reads every provider and the primary" do
    settings = HttpsMailDelivery.settings_from_env(
      "MAIL_PRIMARY" => "cloudflare", "SENDGRID_PASSWORD" => "SG.x",
      "CLOUDFLARE_EMAIL_TOKEN" => "cf", "CLOUDFLARE_ACCOUNT_ID" => "acct", "RESEND_API_KEY" => "re_x"
    )
    assert_equal({ primary: :cloudflare, sendgrid_api_key: "SG.x", cloudflare_api_token: "cf",
                   cloudflare_account_id: "acct", resend_api_key: "re_x" }, settings)
    assert_equal :sendgrid, HttpsMailDelivery.settings_from_env({})[:primary]
    assert_equal :resend, HttpsMailDelivery.settings_from_env("MAIL_PRIMARY" => "Resend")[:primary]
    assert_equal :sendgrid, HttpsMailDelivery.settings_from_env("MAIL_PRIMARY" => "mailgun")[:primary]
    assert HttpsMailDelivery.any_provider?("RESEND_API_KEY" => "re_x")
  end

  RESEND_SETTINGS = SETTINGS.merge(primary: :cloudflare, resend_api_key: "re_test").freeze

  test "the chain is the primary, then Resend, Cloudflare, SendGrid, skipping unconfigured ones" do
    assert_equal %i[cloudflare resend sendgrid], HttpsMailDelivery.new(RESEND_SETTINGS).chain
    assert_equal %i[sendgrid resend cloudflare], HttpsMailDelivery.new(RESEND_SETTINGS.merge(primary: :sendgrid)).chain
    assert_equal %i[cloudflare resend], HttpsMailDelivery.new(RESEND_SETTINGS.merge(sendgrid_api_key: nil)).chain
    assert_equal %i[cloudflare sendgrid], HttpsMailDelivery.new(SETTINGS.merge(primary: :cloudflare)).chain
  end

  test "with Cloudflare primary and Resend set, a Cloudflare 429 goes out through Resend" do
    stub_request(:post, CLOUDFLARE).to_return(status: 429, body: "throttled")
    stub_request(:post, RESEND).with(headers: { "Authorization" => "Bearer re_test" }).to_return(status: 200, body: '{"id":"x"}')
    reported = []

    Rails.error.stub(:report, ->(error, **opts) { reported << [ error, opts ] }) { deliver(RESEND_SETTINGS) }

    assert_not_requested :post, SENDGRID
    assert_equal "resend", @mail.delivery_provider
    _, opts = reported.sole
    assert_equal :cloudflare, opts[:context][:primary]
    assert_equal :resend, opts[:context][:backup]
  end

  test "when Cloudflare and Resend both fail, SendGrid sends it and both failures are reported" do
    stub_request(:post, CLOUDFLARE).to_return(status: 429, body: "throttled")
    stub_request(:post, RESEND).to_timeout
    stub_request(:post, SENDGRID).to_return(status: 202)
    reported = []

    Rails.error.stub(:report, ->(error, **opts) { reported << [ error, opts ] }) { deliver(RESEND_SETTINGS) }

    assert_equal "sendgrid", @mail.delivery_provider
    assert_equal [ %i[cloudflare resend], %i[resend sendgrid] ],
                 reported.map { |_, opts| opts[:context].values_at(:primary, :backup) }
  end

  test "raises the last provider's error when every one fails" do
    stub_request(:post, CLOUDFLARE).to_return(status: 429)
    stub_request(:post, RESEND).to_return(status: 500)
    stub_request(:post, SENDGRID).to_return(status: 503, body: "down")

    Rails.error.stub(:report, ->(*, **) { }) do
      error = assert_raises(HttpsMailDelivery::Error) { deliver(RESEND_SETTINGS) }
      assert_match "SendGrid returned 503", error.message
    end
  end

  test "Resend gets the message translated to its JSON" do
    @mail.attachments["menu.pdf"] = { mime_type: "application/pdf", content: "%PDF-1" }
    payload = HttpsMailDelivery.resend_payload(@mail)

    assert_equal "Motzi <no-reply@motzibread.com>", payload[:from]
    assert_equal [ "Member One <member@example.com>" ], payload[:to]
    assert_equal [ "partner@example.com" ], payload[:cc], "cc drops an address already in to"
    assert_equal [ "hello@motzibread.com" ], payload[:reply_to]
    assert_equal "Your order", payload[:subject]
    assert_equal "plain hi", payload[:text]
    assert_equal "<p>hi</p>", payload[:html]
    assert_equal "<analysis-42@motzibread.com>", payload[:headers]["Message-ID"], "reply-ingress matches on this"
    assert_equal "<https://motzibread.com/unsubscribe/x>", payload[:headers]["List-Unsubscribe"]
    attachment = payload[:attachments].sole
    assert_equal "menu.pdf", attachment[:filename]
    assert_equal "application/pdf", attachment[:content_type]
    assert_equal "%PDF-1", attachment[:content].unpack1("m0")
  end

  test "an email sent through Resend is recorded as resend on its ahoy message" do
    assert Ahoy::Message.new(provider: :resend).sent_via_resend?
  end

  SUPPRESSED_BODY = '{"success":false,"errors":[{"code":10205,"message":"email.sending.error.email.recipient_suppressed"}],"messages":[],"result":null}'.freeze

  def one_recipient_mail(to)
    Mail.new do
      from "Motzi <no-reply@motzibread.com>"
      to to
      subject "Make your selection soon!"
      body "hi"
    end
  end

  # error_events #4192, #4193: a holiday reminder to suppressed addresses went
  # out through Resend after Cloudflare refused it
  test "a suppressed recipient isn't sent through a backup, and the member's bulk email is turned off" do
    member = users(:adrian)
    @mail = one_recipient_mail(member.email)
    stub_request(:post, CLOUDFLARE).to_return(status: 400, body: SUPPRESSED_BODY)
    reported = []

    Rails.error.stub(:report, ->(error, **opts) { reported << [ error, opts ] }) { deliver(RESEND_SETTINGS) }

    assert_not_requested :post, RESEND
    assert_not_requested :post, SENDGRID
    assert_empty reported
    assert_equal "suppressed", @mail.delivery_provider
    member.reload
    assert_not member.receive_weekly_menu
    assert_not member.receive_havent_ordered_reminder
    assert_not member.receive_day_of_reminder
    comment = ActiveAdmin::Comment.where(resource: member).sole
    assert_match "Cloudflare refused to deliver to #{member.email}", comment.body
    assert_match "Make your selection soon!", comment.body
  end

  test "a tracked email to a suppressed address saves suppressed on its ahoy message" do
    ActionMailer::Base.add_delivery_method :https_api_test, HttpsMailDelivery, **RESEND_SETTINGS
    previous = ConfirmationMailer.delivery_method
    ConfirmationMailer.delivery_method = :https_api_test
    stub_request(:post, CLOUDFLARE).to_return(status: 400, body: SUPPRESSED_BODY)
    order = orders(:adrian_week1) # one address (Kyle's fixture also has an additional email)

    ConfirmationMailer.with(order: order).order_email.deliver_now

    assert_not_requested :post, RESEND
    assert Ahoy::Message.last.sent_via_suppressed?
    assert_not order.user.reload.receive_weekly_menu
  ensure
    ConfirmationMailer.delivery_method = previous
  end

  test "a second suppressed send to the same member doesn't add another comment" do
    member = users(:adrian)
    stub_request(:post, CLOUDFLARE).to_return(status: 400, body: SUPPRESSED_BODY)

    2.times do
      @mail = one_recipient_mail(member.email)
      deliver(RESEND_SETTINGS)
    end

    assert_equal 1, ActiveAdmin::Comment.where(resource: member).count
  end

  test "a suppressed address that isn't a member is just skipped" do
    @mail = one_recipient_mail("stranger@example.com")
    stub_request(:post, CLOUDFLARE).to_return(status: 400, body: SUPPRESSED_BODY)

    assert_no_difference -> { ActiveAdmin::Comment.count } do
      deliver(RESEND_SETTINGS)
    end
    assert_not_requested :post, RESEND
  end

  test "a suppressed message to several addresses still fails over, for the others" do
    stub_request(:post, CLOUDFLARE).to_return(status: 400, body: SUPPRESSED_BODY)
    stub_request(:post, RESEND).to_return(status: 200, body: '{"id":"x"}')

    Rails.error.stub(:report, ->(*, **) { }) { deliver(RESEND_SETTINGS) }

    assert_equal "resend", @mail.delivery_provider
  end

  test "another Cloudflare 400 still fails over" do
    @mail = one_recipient_mail(users(:adrian).email)
    stub_request(:post, CLOUDFLARE).to_return(status: 400, body: '{"success":false,"errors":[{"code":10001,"message":"invalid"}]}')
    stub_request(:post, RESEND).to_return(status: 200, body: '{"id":"x"}')

    Rails.error.stub(:report, ->(*, **) { }) { deliver(RESEND_SETTINGS) }

    assert_equal "resend", @mail.delivery_provider
    assert users(:adrian).reload.receive_weekly_menu
  end
end
