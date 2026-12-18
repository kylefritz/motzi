require "test_helper"

class ContactMessageTriageJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  CLEF_URL = %r{\Ahttps://api\.cloudflare\.com/client/v4/accounts/acct-123/ai/run/@cf/cloudflare/clef\z}

  setup do
    @msg = ContactMessage.create!(name: "Pat", email: "pat@example.com", message: "Do you sell gift cards?")
  end

  def with_clef(&)
    with_env("CLOUDFLARE_ACCOUNT_ID" => "acct-123", "CLOUDFLARE_AI_TOKEN" => "ai-token", &)
  end

  def stub_clef(probability)
    stub_request(:post, CLEF_URL)
      .with(headers: { "Authorization" => "Bearer ai-token" })
      .to_return(status: 200, headers: { "Content-Type" => "application/json" }, body: {
        result: { model: "clef", answers: { solicitation: { type: "noul", noul: probability } },
                  usage: { input_tokens: 400, output_tokens: 0 } },
        success: true, errors: []
      }.to_json)
  end

  test "a customer's question is emailed, with Clef's score kept" do
    stub_clef(0.02)
    with_clef do
      assert_emails(1) { ContactMessageTriageJob.perform_now(@msg) }
    end
    @msg.reload
    assert_not @msg.spam?
    assert_in_delta 0.02, @msg.spam_score
    assert @msg.notified_at.present?
  end

  test "a sales pitch is kept as spam and not emailed" do
    stub_clef(0.98)
    with_clef do
      assert_emails(0) { ContactMessageTriageJob.perform_now(@msg) }
    end
    @msg.reload
    assert @msg.spam?
    assert_equal [ "solicitation" ], @msg.spam_reasons
    assert_in_delta 0.98, @msg.spam_score
    assert_nil @msg.notified_at
  end

  test "Clef sees the message, and the question is about selling to the bakery" do
    stub_clef(0.1)
    with_clef { ContactMessageTriageJob.perform_now(@msg) }

    assert_requested(:post, CLEF_URL) do |req|
      body = JSON.parse(req.body)
      body["model"] == "clef" &&
        body.dig("state", "message") == "Do you sell gift cards?" &&
        body.dig("questions", "solicitation", "type") == "noul" &&
        body.dig("questions", "solicitation", "instructions").include?("bakery")
    end
  end

  test "without a Workers AI token the message is emailed" do
    with_env("CLOUDFLARE_AI_TOKEN" => nil) do
      assert_emails(1) { ContactMessageTriageJob.perform_now(@msg) }
    end
    assert_not @msg.reload.spam?
  end

  test "when Clef is down the message is still emailed" do
    stub_request(:post, CLEF_URL).to_return(status: 500, body: "oops")
    with_clef do
      assert_emails(1) { ContactMessageTriageJob.perform_now(@msg) }
    end
    assert_not @msg.reload.spam?
  end

  test "when Clef times out the message is still emailed" do
    stub_request(:post, CLEF_URL).to_timeout
    with_clef do
      assert_emails(1) { ContactMessageTriageJob.perform_now(@msg) }
    end
  end

  test "a message the form already flagged isn't sent to Clef or emailed" do
    @msg.mark_spam!(:turnstile)
    with_clef do
      assert_emails(0) { ContactMessageTriageJob.perform_now(@msg) }
    end
    assert_not_requested(:post, CLEF_URL)
  end
end
