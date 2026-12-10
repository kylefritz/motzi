require "test_helper"
require "webmock/minitest"
require "log_shipper"

class LogShipperTest < ActiveSupport::TestCase
  URL = "https://logs.example.test/motzi"
  INGEST = "#{URL}/ingest"
  ENABLED = { "LOG_SHIP_URL" => URL, "LOG_SHIP_TOKEN" => "write-token" }.freeze

  setup do
    @bodies = []
    stub_request(:post, INGEST).to_return do |request|
      @bodies << JSON.parse(request.body)
      { status: 204 }
    end
  end

  def shipper(**opts)
    LogShipper.new(url: URL, token: "write-token", autostart: false, **opts)
  end

  def shipped_messages
    @bodies.flat_map { |body| body["lines"].map { |line| line["msg"] } }
  end

  test "enabled only with a URL and token, and never on Heroku" do
    assert LogShipper.enabled?(ENABLED)
    assert_not LogShipper.enabled?({})
    assert_not LogShipper.enabled?(ENABLED.except("LOG_SHIP_TOKEN"))
    assert_not LogShipper.enabled?(ENABLED.merge("LOG_SHIP_URL" => " "))
    assert_not LogShipper.enabled?(ENABLED.merge("DYNO" => "web.1"))
  end

  test "tee is a no-op (the io itself) when unset or on Heroku" do
    io = StringIO.new
    assert_same io, LogShipper.tee(io, {})
    assert_same io, LogShipper.tee(io, ENABLED.merge("DYNO" => "web.1"))
  end

  test "the tee writes to stdout and queues the same line, tags included, without running tagged blocks twice" do
    io = StringIO.new
    tee = LogShipper::Tee.new(io, shipper(process: "web"))
    # Built the way config/environments/production.rb builds it.
    plain = ActiveSupport::Logger.new(tee)
    plain.formatter = ::Logger::Formatter.new
    logger = ActiveSupport::TaggedLogging.new(plain)
    broadcast = ActiveSupport::BroadcastLogger.new(logger)

    runs = 0
    broadcast.tagged("req-1") { runs += 1; broadcast.info("Started GET /menu") }

    assert_equal 1, runs
    assert_match(/INFO -- : \[req-1\] Started GET \/menu\n\z/, io.string)
    tee.shipper.drain
    line = @bodies.sole["lines"].sole
    assert_equal io.string.chomp, line["msg"]
    assert_equal "app", line["source"]
    assert_equal "web", line["proc"]
    assert Time.iso8601(line["t"])
  end

  test "drain posts queued lines as one authenticated batch" do
    s = shipper
    s.write("one\n")
    s.write("two\n")
    s.write("") # nothing to ship
    s.drain

    assert_equal %w[one two], shipped_messages
    assert_requested(:post, INGEST, times: 1) do |request|
      request.headers["Authorization"] == "Bearer write-token" &&
        request.headers["Content-Type"] == "application/json" &&
        request.headers["X-Batch-Id"].present?
    end
  end

  test "the background thread posts in batches of at most batch_size" do
    s = LogShipper.new(url: URL, token: "write-token", batch_size: 2, flush_interval: 0.05)
    5.times { |i| s.write("line #{i}") }
    wait_until { shipped_messages.size == 5 }

    assert_equal (0..4).map { |i| "line #{i}" }, shipped_messages
    assert @bodies.all? { |body| body["lines"].size <= 2 }
    assert_operator @bodies.size, :>=, 3
  ensure
    s&.shutdown
  end

  test "shutdown posts what's still queued" do
    s = LogShipper.new(url: URL, token: "write-token", flush_interval: 60)
    s.write("last words")
    s.shutdown(timeout: 5)

    assert_equal [ "last words" ], shipped_messages
    assert_not s.thread_alive?
    s.write("after shutdown") # dropped, doesn't raise
  end

  test "drops lines when the queue is full, counts them, and ships the count" do
    s = shipper(max_queue: 2)
    5.times { |i| s.write("line #{i}") }

    assert_equal 2, s.queued
    assert_equal 3, s.dropped
    s.drain
    assert_equal [ "line 0", "line 1", "log-shipper: dropped 3 lines (queue full)" ], shipped_messages
    assert_equal 0, s.dropped
  end

  test "HTTP failures and timeouts never raise, and warn on stderr instead of the logger" do
    stub_request(:post, INGEST).to_raise(Errno::ECONNREFUSED)
    s = shipper
    s.write("x")
    _out, err = capture_io { assert_nothing_raised { s.drain } }
    assert_match(/\[LogShipper\] post failed: Errno::ECONNREFUSED/, err)

    stub_request(:post, INGEST).to_timeout
    s = shipper
    s.write("x")
    capture_io { assert_nothing_raised { s.drain } }
  end

  test "retries a 5xx once, and gives up on a 4xx" do
    stub_request(:post, INGEST).to_return(status: 503)
    s = shipper
    s.define_singleton_method(:sleep) { |_seconds| nil }
    s.write("x")
    capture_io { s.drain }
    assert_requested(:post, INGEST, times: 2)

    WebMock.reset!
    stub_request(:post, INGEST).to_return(status: 401)
    s = shipper
    s.write("x")
    capture_io { s.drain }
    assert_requested(:post, INGEST, times: 1)
  end

  test "lines logged while posting aren't queued, so the shipper can't feed itself" do
    s = shipper
    stub_request(:post, INGEST).to_return do |request|
      s.write("logged from inside the HTTP call")
      @bodies << JSON.parse(request.body)
      { status: 204 }
    end
    s.write("real line")
    s.drain

    assert_equal [ "real line" ], shipped_messages
    assert_equal 0, s.queued
  end

  test "after a fork the child starts a fresh queue instead of reusing the parent's" do
    s = shipper
    s.write("parent line")
    s.instance_variable_set(:@pid, -1) # as if this process were a fork
    s.write("child line")
    s.drain

    assert_equal [ "child line" ], shipped_messages
  end

  private

  def wait_until(timeout: 3)
    deadline = Time.now + timeout
    sleep 0.01 until yield || Time.now > deadline
    assert yield, "timed out waiting"
  end
end
