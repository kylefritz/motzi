require "test_helper"
require "minitest/mock"

class SampleProcessMemoryJobTest < ActiveSupport::TestCase
  ERROR_CLASS = "SampleProcessMemoryJob::HighMemory".freeze

  setup do
    DynoMetric.delete_all
    @env = ENV.to_h.slice("DYNO", "RAILWAY_SERVICE_NAME", "MEMORY_WARN_MB", "MEMORY_WARN_SAMPLES")
    ENV.delete("DYNO")
    ENV["RAILWAY_SERVICE_NAME"] = "motzi"
    ENV["MEMORY_WARN_MB"] = "600"
    ENV["MEMORY_WARN_SAMPLES"] = "3"
  end

  teardown do
    %w[DYNO RAILWAY_SERVICE_NAME MEMORY_WARN_MB MEMORY_WARN_SAMPLES].each do |k|
      @env.key?(k) ? ENV[k] = @env[k] : ENV.delete(k)
    end
  end

  test "records an in-process sample with the threshold and boot time" do
    stub_rss(432.5, processes: 2) do
      assert_difference "DynoMetric.count", 1 do
        SampleProcessMemoryJob.perform_now
      end
    end

    metric = DynoMetric.last
    assert_equal DynoMetric::PROCESS, metric.source
    assert_equal "motzi", metric.dyno
    assert_in_delta 432.5, metric.memory_rss, 0.01
    assert_in_delta 432.5, metric.memory_total, 0.01
    assert_in_delta 600.0, metric.memory_threshold, 0.01
    assert_equal 2, metric.process_count
    assert_equal ProcessMemory.booted_at.to_i, metric.booted_at.to_i
  end

  test "samples the real process when nothing is stubbed" do
    assert_difference "DynoMetric.process_samples.count", 1 do
      SampleProcessMemoryJob.perform_now
    end
    assert_operator DynoMetric.last.memory_rss, :>, 10
  end

  test "skips without a sample when memory can't be read" do
    ProcessMemory.stub(:new, Struct.new(:snapshot).new(nil)) do
      assert_no_difference "DynoMetric.count" do
        SampleProcessMemoryJob.perform_now
      end
    end
  end

  test "reports one warning per high-memory episode, after the third sample over the line" do
    events = -> { ErrorEvent.where(error_class: ERROR_CLASS).count }

    # Two over the line: not sustained yet.
    assert_no_difference(events) { sample(700, 650) }
    # Third in a row: reported.
    assert_difference(events, 1) { sample(710) }
    event = ErrorEvent.where(error_class: ERROR_CLASS).last
    assert_match(/motzi memory stayed above 600MB for 3 samples in a row \(now 710MB/, event.message)
    assert_equal "warning", event.context["severity"]
    assert_equal true, event.context["handled"]

    # Still high: same episode, nothing new.
    assert_no_difference(events) { sample(720, 730, 740) }

    # Back under, then high again: a new episode once it's sustained.
    assert_no_difference(events) { sample(400, 700, 700) }
    assert_difference(events, 1) { sample(700) }
  end

  test "a brief spike isn't an episode" do
    assert_no_difference(-> { ErrorEvent.where(error_class: ERROR_CLASS).count }) do
      sample(400, 900, 900, 400, 900, 400)
    end
  end

  test "episodes are tracked per series" do
    assert_no_difference(-> { ErrorEvent.where(error_class: ERROR_CLASS).count }) do
      sample(700, 700)
      ENV["RAILWAY_SERVICE_NAME"] = "other"
      sample(700)
    end
  end

  private

  def sample(*rss_values)
    rss_values.each do |rss|
      travel 10.minutes
      stub_rss(rss) { SampleProcessMemoryJob.perform_now }
    end
  end

  def stub_rss(rss_mb, processes: 1, &block)
    snapshot = ProcessMemory::Snapshot.new(rss_mb: rss_mb, process_count: processes, root_pid: Process.pid)
    ProcessMemory.stub(:new, Struct.new(:snapshot).new(snapshot), &block)
  end
end
