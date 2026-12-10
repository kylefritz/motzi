require "test_helper"
require "webmock/minitest"

class CaptureDynoMetricsJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  SAMPLE_LOGS = File.read(Rails.root.join("test/fixtures/files/heroku_memory_logs.txt"))

  # Assertions read back the rows the job writes; start without the fixtures.
  # The job only runs on Heroku, which sets DYNO.
  setup do
    DynoMetric.delete_all
    @original_dyno = ENV["DYNO"]
    ENV["DYNO"] = "worker.1"
  end

  teardown { @original_dyno ? ENV["DYNO"] = @original_dyno : ENV.delete("DYNO") }

  test "perform does nothing off Heroku (no DYNO)" do
    ENV.delete("DYNO")
    ENV["HEROKU_API_KEY"] ||= "test-key-for-ci"

    assert_no_difference "DynoMetric.count" do
      CaptureDynoMetricsJob.perform_now
    end
    assert_not_requested :post, "https://api.heroku.com/apps/motzibread/log-sessions"
  end

  test "rows it writes are tagged as Heroku log samples" do
    ENV["HEROKU_API_KEY"] ||= "test-key-for-ci"
    stub_heroku_api(SAMPLE_LOGS) { CaptureDynoMetricsJob.perform_now }

    assert_equal [ DynoMetric::HEROKU_LOG ], DynoMetric.distinct.pluck(:source)
  end

  test "parse_log_lines extracts memory samples grouped by dyno" do
    job = CaptureDynoMetricsJob.new
    result = job.send(:parse_log_lines, SAMPLE_LOGS)

    assert_equal 2, result.size
    assert_includes result.keys, "web.1"
    assert_includes result.keys, "worker.1"

    web = result["web.1"]
    assert_in_delta 958.8, web[:memory_total], 0.01
    assert_in_delta 750.0, web[:memory_rss], 0.01
    assert_in_delta 196.0, web[:memory_swap], 0.01
    assert_in_delta 512.0, web[:memory_quota], 0.01
    assert_equal 6, web[:r14_count]

    worker = result["worker.1"]
    assert_in_delta 200.0, worker[:memory_total], 0.01
    assert_equal 0, worker[:r14_count]
  end

  # R14 is a soft warning and only counted. R15 is the dyno being killed: it
  # gets its own count and each one goes to error tracking.
  R15_LINES = <<~LOG
    2026-03-28T16:34:01.000000+00:00 heroku[worker.1]: Error R15 (Memory quota vastly exceeded)
    2026-03-28T16:34:02.000000+00:00 heroku[worker.1]: Stopping process with SIGKILL
    2026-03-28T16:44:01.000000+00:00 heroku[worker.1]: Error R15 (Memory quota vastly exceeded)
  LOG

  test "parse_log_lines counts R15 separately from R14" do
    result = CaptureDynoMetricsJob.new.send(:parse_log_lines, SAMPLE_LOGS + R15_LINES)

    assert_equal 2, result["worker.1"][:r15_count]
    assert_equal 0, result["worker.1"][:r14_count]
    assert_equal 0, result["web.1"][:r15_count]
    assert_equal 6, result["web.1"][:r14_count]
    assert_includes result["worker.1"][:errors_summary], "Error R15", "still listed with the dyno's errors"
  end

  test "perform stores the R15 count and reports each R15 to error tracking" do
    ENV["HEROKU_API_KEY"] ||= "test-key-for-ci"

    assert_difference -> { ErrorEvent.where(error_class: "CaptureDynoMetricsJob::DynoKilled").count }, 2 do
      stub_heroku_api(SAMPLE_LOGS + R15_LINES) { CaptureDynoMetricsJob.perform_now }
    end

    assert_equal 2, DynoMetric.find_by(dyno: "worker.1").r15_count
    assert_equal 0, DynoMetric.find_by(dyno: "web.1").r15_count
    event = ErrorEvent.where(error_class: "CaptureDynoMetricsJob::DynoKilled").last
    assert_match(/worker\.1.*R15 \(Memory quota vastly exceeded\)/, event.message)
    assert_equal true, event.context["handled"]
  end

  test "perform reports nothing for R14s" do
    ENV["HEROKU_API_KEY"] ||= "test-key-for-ci"

    assert_no_difference "ErrorEvent.count" do
      stub_heroku_api(SAMPLE_LOGS) { CaptureDynoMetricsJob.perform_now }
    end
  end

  test "parse_log_lines returns empty hash for logs without memory samples" do
    job = CaptureDynoMetricsJob.new
    result = job.send(:parse_log_lines, "2026-03-28T16:33:03+00:00 app[web.1]: some random log line\n")
    assert_equal({}, result)
  end

  test "parse_log_lines scrubs invalid UTF-8 so errors_summary can be persisted" do
    job = CaptureDynoMetricsJob.new
    # Logplex bodies arrive as binary and can contain invalid bytes (e.g. 0x8f)
    bad_line = "2026-06-09T01:33:00+00:00 app[worker.1]: Error processing \x8f payload\n".b
    result = job.send(:parse_log_lines, SAMPLE_LOGS.b + bad_line)

    summary = result["worker.1"][:errors_summary]
    assert summary.present?, "Expected the error line to be captured"
    assert summary.valid_encoding?, "errors_summary should be valid UTF-8"
    assert_includes summary, "Error processing ? payload"
  end

  test "perform creates DynoMetric records" do
    ENV["HEROKU_API_KEY"] ||= "test-key-for-ci"
    stub_heroku_api(SAMPLE_LOGS) do
      assert_difference "DynoMetric.count", 2 do
        CaptureDynoMetricsJob.perform_now
      end
    end

    web_metric = DynoMetric.find_by(dyno: "web.1")
    assert_in_delta 958.8, web_metric.memory_total, 0.01
    assert_equal 6, web_metric.r14_count
  end

  test "perform reads the last 30 minutes from the log drain when it's configured" do
    env = ENV.to_h.slice("LOG_DRAIN_URL", "LOG_DRAIN_READ_TOKEN")
    ENV["LOG_DRAIN_URL"] = "https://logs.example.test/motzi"
    ENV["LOG_DRAIN_READ_TOKEN"] = "read-token"

    freeze_time do
      drain = stub_request(:get, "https://logs.example.test/motzi/logs")
        .with(query: { since: 30.minutes.ago.utc.iso8601(3) })
        .to_return(status: 200, body: SAMPLE_LOGS)

      assert_difference "DynoMetric.count", 2 do
        CaptureDynoMetricsJob.perform_now
      end
      assert_requested drain
      assert_not_requested :post, "https://api.heroku.com/apps/motzibread/log-sessions"
    end
  ensure
    %w[LOG_DRAIN_URL LOG_DRAIN_READ_TOKEN].each { |k| env.key?(k) ? ENV[k] = env[k] : ENV.delete(k) }
  end

  # error_events #3202, #3235: a transient 500 from the log drain failed the run.
  test "perform retries later when the log drain has a server error" do
    env = ENV.to_h.slice("LOG_DRAIN_URL", "LOG_DRAIN_READ_TOKEN")
    ENV["LOG_DRAIN_URL"] = "https://logs.example.test/motzi"
    ENV["LOG_DRAIN_READ_TOKEN"] = "read-token"
    stub_request(:get, "https://logs.example.test/motzi/logs").with(query: hash_including({})).to_return(status: 503)

    assert_enqueued_with(job: CaptureDynoMetricsJob) do
      assert_no_difference "DynoMetric.count" do
        CaptureDynoMetricsJob.perform_now
      end
    end
  ensure
    %w[LOG_DRAIN_URL LOG_DRAIN_READ_TOKEN].each { |k| env.key?(k) ? ENV[k] = env[k] : ENV.delete(k) }
  end

  test "perform logs warning and exits when HEROKU_API_KEY missing" do
    original = ENV["HEROKU_API_KEY"]
    ENV.delete("HEROKU_API_KEY")

    assert_no_difference "DynoMetric.count" do
      CaptureDynoMetricsJob.perform_now
    end
  ensure
    ENV["HEROKU_API_KEY"] = original
  end

  private

  def stub_heroku_api(log_content)
    log_session_response = { "logplex_url" => "https://example.com/logs" }.to_json

    session_stub = stub_request(:post, "https://api.heroku.com/apps/motzibread/log-sessions")
      .to_return(status: 200, body: log_session_response, headers: { "Content-Type" => "application/json" })

    logs_stub = stub_request(:get, "https://example.com/logs")
      .to_return(status: 200, body: log_content)

    yield

    assert_requested session_stub
    assert_requested logs_stub
  end
end
