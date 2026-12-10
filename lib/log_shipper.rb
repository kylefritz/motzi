# Ships this process's Rails log to the log drain worker
# (cloudflare/workers/log-drain, POST /<app>/ingest), so LogDrain.fetch and
# bin/prod-logs keep working where the platform has no log drain (Railway).
# Heroku has its own drain, so this never runs there.
#
# config/environments/production.rb builds the stdout logger on
# LogShipper.tee(STDOUT): every formatted line still goes to stdout (the
# platform's own log view) and is also pushed onto a bounded in-memory queue.
# A background thread posts batches every FLUSH_INTERVAL seconds or
# BATCH_SIZE lines. Logging never waits on the network: when the queue is
# full, lines are dropped and counted, and the count is shipped as a line of
# its own.
#
# Why a tee on the device instead of Rails.logger.broadcast_to: a second
# TaggedLogging logger in the broadcast makes BroadcastLogger run every
# `tagged { ... }` block once per logger, so Active Job would perform each
# job twice. Teeing the device ships exactly the stdout lines, tags included.
#
# Enabled by LOG_SHIP_URL (e.g. https://logs.thepuff.co/motzi) and
# LOG_SHIP_TOKEN (the worker's DRAIN_TOKEN). LOG_SHIP_PROCESS names the
# process in each line, "app[web]: …" by default.
require "net/http"
require "json"
require "securerandom"
require "uri"

class LogShipper
  MAX_QUEUE = 10_000
  BATCH_SIZE = 500
  FLUSH_INTERVAL = 2.0 # seconds
  SHUTDOWN_TIMEOUT = 5.0
  ATTEMPTS = 2
  OPEN_TIMEOUT = 2
  IO_TIMEOUT = 5

  # Set on any thread that is posting, so anything logged meanwhile (an HTTP
  # library, an instrumentation subscriber) isn't queued, which could loop.
  SHIPPING = :log_shipper_shipping

  def self.enabled?(env = ENV)
    present?(env["LOG_SHIP_URL"]) && present?(env["LOG_SHIP_TOKEN"]) && !present?(env["DYNO"])
  end

  # The device for the production logger: `io` itself when shipping is off,
  # otherwise a Tee that writes to `io` and queues each line.
  def self.tee(io, env = ENV)
    return io unless enabled?(env)

    process = present?(env["LOG_SHIP_PROCESS"]) ? env["LOG_SHIP_PROCESS"] : "web"
    shipper = new(url: env["LOG_SHIP_URL"], token: env["LOG_SHIP_TOKEN"], process:)
    at_exit { shipper.shutdown }
    Tee.new(io, shipper)
  end

  def self.present?(value)
    !value.nil? && !value.strip.empty?
  end
  private_class_method :present?

  # IO-like device for ::Logger: stdout first, then the queue.
  class Tee
    attr_reader :io, :shipper

    def initialize(io, shipper)
      @io = io
      @shipper = shipper
    end

    def write(*messages)
      @io.write(*messages)
    ensure
      @shipper.write(messages.join)
    end

    # Logger closes its device on reopen/close; never close stdout.
    def close
      @shipper.shutdown
    end

    def flush = @io.flush
    def sync = @io.sync
    def sync=(value)
      @io.sync = value
    end
  end

  attr_reader :dropped

  def initialize(url:, token:, process: "web", max_queue: MAX_QUEUE, batch_size: BATCH_SIZE,
                 flush_interval: FLUSH_INTERVAL, autostart: true)
    @uri = URI("#{url.chomp("/")}/ingest")
    @token = token
    @process = process
    @max_queue = max_queue
    @batch_size = batch_size
    @flush_interval = flush_interval
    @autostart = autostart
    reset
  end

  # Called on whatever thread logged. Never blocks, raises or logs.
  def write(message)
    return if Thread.current[SHIPPING]

    reset if @pid != Process.pid # forked: the parent's thread didn't come along
    start if @autostart
    text = message.to_s.chomp
    return if text.empty?

    begin
      @queue.push(record(text), true)
    rescue ThreadError, ClosedQueueError # full, or shutting down
      @lock.synchronize { @dropped += 1 }
    end
    nil
  rescue StandardError
    nil
  end

  # Stop taking lines and give the thread up to `timeout` to post what's
  # queued. Called at exit.
  def shutdown(timeout: SHUTDOWN_TIMEOUT)
    return unless @pid == Process.pid

    @queue.close
    if @thread
      @thread.join(timeout)
    else
      drain
    end
  rescue StandardError
    nil
  end

  # Post everything queued so far, on the calling thread.
  def drain
    batch = []
    batch << @queue.pop(true) until @queue.empty?
  rescue ThreadError
    nil
  ensure
    ship(batch || [])
  end

  def queued
    @queue.size
  end

  def thread_alive?
    @thread&.alive? || false
  end

  private

  def reset
    @lock = Mutex.new
    @pid = Process.pid
    @queue = Thread::SizedQueue.new(@max_queue)
    @thread = nil
    @dropped = 0
  end

  def record(msg)
    { t: Time.now.utc.iso8601(6), source: "app", proc: @process, msg: }
  end

  def start
    return if @thread&.alive?

    @lock.synchronize do
      next if @thread&.alive? || @queue.closed?

      @thread = Thread.new { run }
      @thread.name = "log-shipper"
    end
  end

  def run
    Thread.current[SHIPPING] = true
    Thread.current.report_on_exception = false
    loop do
      batch = []
      deadline = monotonic + @flush_interval
      while batch.size < @batch_size
        remaining = deadline - monotonic
        break if remaining <= 0

        item = @queue.pop(timeout: remaining)
        break if item.nil? # timed out, or closed and empty

        batch << item
      end
      ship(batch)
      break if @queue.closed? && @queue.empty?
    end
  rescue StandardError => e
    warn_throttled("shipper thread stopped: #{e.class}: #{e.message}")
  end

  def ship(batch)
    dropped = @lock.synchronize { @dropped.tap { @dropped = 0 } }
    batch += [ record("log-shipper: dropped #{dropped} lines (queue full)") ] if dropped.positive?
    return if batch.empty?

    body = JSON.generate(lines: batch)
    batch_id = SecureRandom.uuid # the worker stores a retried batch once
    ATTEMPTS.times do |attempt|
      return if post(body, batch_id)

      sleep(0.5) if attempt + 1 < ATTEMPTS
    end
  end

  # True when the worker took the batch, or rejected it for good (4xx other
  # than 429), so it isn't retried.
  def post(body, batch_id)
    previous = Thread.current[SHIPPING]
    Thread.current[SHIPPING] = true
    request = Net::HTTP::Post.new(@uri)
    request["Authorization"] = "Bearer #{@token}"
    request["Content-Type"] = "application/json"
    request["X-Batch-Id"] = batch_id
    request.body = body
    response = Net::HTTP.start(@uri.hostname, @uri.port, use_ssl: @uri.scheme == "https",
                               open_timeout: OPEN_TIMEOUT, read_timeout: IO_TIMEOUT, write_timeout: IO_TIMEOUT) do |http|
      http.request(request)
    end
    return true if response.is_a?(Net::HTTPSuccess)

    warn_throttled("log drain returned #{response.code}")
    !response.is_a?(Net::HTTPServerError) && response.code != "429"
  rescue StandardError => e
    warn_throttled("post failed: #{e.class}: #{e.message}")
    false
  ensure
    Thread.current[SHIPPING] = previous
  end

  # Straight to stderr (the platform's log view), never the Rails logger, and
  # at most once a minute so an outage doesn't flood it.
  def warn_throttled(message)
    now = monotonic
    return if @last_warning && now - @last_warning < 60

    @last_warning = now
    $stderr.puts("[LogShipper] #{message}")
  rescue StandardError
    nil
  end

  def monotonic
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
