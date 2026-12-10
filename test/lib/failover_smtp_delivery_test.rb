require "test_helper"
require "minitest/mock"
require "failover_smtp_delivery"

class FailoverSmtpDeliveryTest < ActiveSupport::TestCase
  PRIMARY = { address: "smtp.sendgrid.net", port: 587 }.freeze
  BACKUP = FailoverSmtpDelivery.cloudflare_settings("cf-token", domain: "motzibread.com")

  # Stands in for Mail::SMTP: records what it delivered, or raises.
  class FakeSmtp
    attr_reader :settings, :delivered

    def initialize(settings, error: nil)
      @settings = settings
      @error = error
      @delivered = []
    end

    def deliver!(mail)
      raise @error if @error

      @delivered << mail
    end
  end

  setup do
    @mail = Mail.new(from: "no-reply@motzibread.com", to: "member@example.com", subject: "Your order", body: "hi")
  end

  # Builds FakeSmtp servers keyed by address; primary_error makes the primary fail.
  def with_servers(primary_error: nil, backup_error: nil)
    servers = {}
    factory = lambda do |settings|
      error = settings[:address] == PRIMARY[:address] ? primary_error : backup_error
      servers[settings[:address]] = FakeSmtp.new(settings, error: error)
    end
    Mail::SMTP.stub(:new, factory) { yield servers }
  end

  test "sends through the primary when it works, without touching the backup" do
    with_servers do |servers|
      FailoverSmtpDelivery.new(primary: PRIMARY, backup: BACKUP).deliver!(@mail)

      assert_equal [ @mail ], servers["smtp.sendgrid.net"].delivered
      assert_nil servers["smtp.mx.cloudflare.net"]
    end
  end

  test "sends through the backup and reports it when the primary refuses the message" do
    reported = []
    Rails.error.stub(:report, ->(error, **opts) { reported << [ error, opts ] }) do
      with_servers(primary_error: Net::SMTPAuthenticationError.new(nil, message: "535 Authentication failed")) do |servers|
        FailoverSmtpDelivery.new(primary: PRIMARY, backup: BACKUP).deliver!(@mail)

        assert_equal [ @mail ], servers["smtp.mx.cloudflare.net"].delivered
      end
    end

    error, opts = reported.sole
    assert_kind_of Net::SMTPAuthenticationError, error
    assert_equal :warning, opts[:severity]
    assert_equal "smtp.mx.cloudflare.net", opts[:context][:backup]
  end

  test "fails over on network errors reaching the primary" do
    [ Net::OpenTimeout.new, Errno::ECONNREFUSED.new, SocketError.new("getaddrinfo") ].each do |network_error|
      with_servers(primary_error: network_error) do |servers|
        FailoverSmtpDelivery.new(primary: PRIMARY, backup: BACKUP).deliver!(@mail)

        assert_equal [ @mail ], servers["smtp.mx.cloudflare.net"].delivered, network_error.class.name
      end
    end
  end

  test "raises the backup's error when both providers fail, so the mail job retries" do
    with_servers(primary_error: Net::OpenTimeout.new, backup_error: Net::SMTPServerBusy.new(nil, message: "451 4.7.1 rate limited")) do
      assert_raises(Net::SMTPServerBusy) do
        FailoverSmtpDelivery.new(primary: PRIMARY, backup: BACKUP).deliver!(@mail)
      end
    end
  end

  test "raises the primary's error when no backup is configured" do
    with_servers(primary_error: Net::OpenTimeout.new) do
      assert_raises(Net::OpenTimeout) { FailoverSmtpDelivery.new(primary: PRIMARY).deliver!(@mail) }
    end
  end

  test "does not swallow bugs that aren't delivery failures" do
    with_servers(primary_error: ArgumentError.new("bad mail")) do |servers|
      assert_raises(ArgumentError) { FailoverSmtpDelivery.new(primary: PRIMARY, backup: BACKUP).deliver!(@mail) }
      assert_nil servers["smtp.mx.cloudflare.net"]
    end
  end

  test "cloudflare settings use implicit TLS on 465 with the api_token username" do
    assert_equal "smtp.mx.cloudflare.net", BACKUP[:address]
    assert_equal 465, BACKUP[:port]
    assert BACKUP[:tls]
    assert_equal "api_token", BACKUP[:user_name]
    assert_equal "cf-token", BACKUP[:password]
  end
end
