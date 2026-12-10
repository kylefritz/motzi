require "test_helper"

class DynoMetricTest < ActiveSupport::TestCase
  # These check aggregation math on known rows; start without the fixtures.
  setup { DynoMetric.delete_all }

  test "summary_for_period returns avg and max grouped by dyno" do
    base = 2.hours.ago
    DynoMetric.create!(recorded_at: base, dyno: "web.1", memory_total: 300, memory_rss: 280, memory_swap: 0, memory_quota: 512, r14_count: 0)
    DynoMetric.create!(recorded_at: base + 1.hour, dyno: "web.1", memory_total: 500, memory_rss: 450, memory_swap: 20, memory_quota: 512, r14_count: 2)
    DynoMetric.create!(recorded_at: base, dyno: "worker.1", memory_total: 200, memory_rss: 180, memory_swap: 0, memory_quota: 512, r14_count: 0)

    result = DynoMetric.summary_for_period(base - 1.minute, base + 2.hours)

    web = result["web.1"]
    assert_equal 400, web[:avg_memory_total]
    assert_equal 500, web[:max_memory_total]
    assert_equal 512, web[:memory_quota]
    assert_equal 2, web[:total_r14]

    worker = result["worker.1"]
    assert_equal 200, worker[:avg_memory_total]
    assert_equal 0, worker[:total_r14]
  end

  test "existing rows default to the Heroku log source" do
    metric = DynoMetric.create!(recorded_at: 1.hour.ago, dyno: "web.1", memory_total: 300)

    assert_equal DynoMetric::HEROKU_LOG, metric.source
    assert_equal "web.1", metric.series
    assert_not metric.process?
  end

  test "source must be one we know" do
    assert_not DynoMetric.new(recorded_at: Time.current, dyno: "web.1", source: "guess").valid?
  end

  test "over_threshold? compares RSS with the row's own threshold" do
    assert DynoMetric.new(memory_rss: 700, memory_threshold: 600).over_threshold?
    assert_not DynoMetric.new(memory_rss: 600, memory_threshold: 600).over_threshold?
    assert_not DynoMetric.new(memory_rss: 900, memory_threshold: nil).over_threshold?, "Heroku rows have no threshold"
  end

  test "summary_for_period counts high-memory episodes and restarts for in-process samples" do
    base = 3.hours.ago
    boot_a = base - 1.day
    boot_b = base + 1.hour
    rows = [
      [ 500, boot_a ], [ 700, boot_a ], [ 700, boot_a ], [ 700, boot_a ], # episode 1 (3+ over)
      [ 500, boot_a ], [ 700, boot_a ], [ 700, boot_a ],                   # only 2 over: not one
      [ 300, boot_b ], [ 700, boot_b ], [ 700, boot_b ], [ 700, boot_b ]  # restart, then episode 2
    ]
    rows.each_with_index do |(rss, boot), i|
      DynoMetric.create!(source: DynoMetric::PROCESS, dyno: "motzi", recorded_at: base + (i * 10).minutes,
                         memory_rss: rss, memory_total: rss, memory_threshold: 600, process_count: 1, booted_at: boot)
    end

    stats = DynoMetric.summary_for_period(base - 1.minute, Time.current)["motzi (in-process)"]

    assert_equal DynoMetric::PROCESS, stats[:source]
    assert_equal 2, stats[:high_memory_episodes]
    assert_equal 1, stats[:restarts]
    assert_equal 600, stats[:memory_threshold]
    assert_equal 700, stats[:max_memory_total]
    assert_equal 0, stats[:total_r15]
  end

  test "summary_for_period returns empty hash when no records" do
    result = DynoMetric.summary_for_period(1.day.ago, Time.current)
    assert_equal({}, result)
  end
end
