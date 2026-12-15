# Memory samples. Two sources share the table:
#   heroku_log: history only. Read from Heroku log-runtime-metrics lines by
#               the old CaptureDynoMetricsJob (per dyno: total/RSS/swap vs the
#               512MB quota, R14/R15 counts) until the Railway move (#487).
#               Nothing writes these anymore.
#   process:    SampleProcessMemoryJob, RSS of the app's own process tree read
#               in-process (any host), with the warning threshold it was judged
#               against and the process boot time (restarts).
class DynoMetric < ApplicationRecord
  HEROKU_LOG = "heroku_log".freeze
  PROCESS = "process".freeze

  validates :recorded_at, :dyno, presence: true
  validates :source, inclusion: { in: [ HEROKU_LOG, PROCESS ] }

  scope :process_samples, -> { where(source: PROCESS) }

  def process?
    source == PROCESS
  end

  def over_threshold?
    memory_threshold.present? && memory_rss.present? && memory_rss > memory_threshold
  end

  # Name shown in the activity feed and admin. In-process samples get a
  # suffix so they don't merge with a Heroku dyno of the same name.
  def series
    process? ? "#{dyno} (in-process)" : dyno
  end

  # Returns a hash keyed by series name with avg/max memory, Heroku's R14/R15
  # totals, and for in-process series the threshold, high-memory episodes and
  # restarts.
  #   { "web.1" => { avg_memory_total: 340, max_memory_total: 504, memory_quota: 512, total_r14: 2, ... },
  #     "motzi (in-process)" => { avg_memory_total: 420, ..., memory_threshold: 1024, high_memory_episodes: 0, restarts: 1 } }
  def self.summary_for_period(start_time, end_time)
    records = where(recorded_at: start_time..end_time).order(:recorded_at, :id)
    records.group_by(&:series).transform_values do |metrics|
      totals = metrics.map(&:memory_total).compact
      {
        source: metrics.first.source,
        avg_memory_total: totals.any? ? (totals.sum / totals.size).round : 0,
        max_memory_total: totals.max&.round || 0,
        max_memory_rss: metrics.map(&:memory_rss).compact.max&.round,
        max_memory_swap: metrics.map(&:memory_swap).compact.max&.round,
        memory_quota: metrics.last.memory_quota&.round,
        memory_threshold: metrics.last.memory_threshold&.round,
        max_process_count: metrics.map(&:process_count).compact.max,
        total_r14: metrics.sum { |m| m.r14_count.to_i },
        total_r15: metrics.sum { |m| m.r15_count.to_i },
        high_memory_episodes: high_memory_episodes(metrics),
        restarts: restarts(metrics),
        sample_count: metrics.size,
        errors: metrics.filter_map(&:errors_summary).flat_map { |s| s.lines.map(&:strip) }.uniq.first(20)
      }
    end
  end

  # Runs of at least ProcessMemory.warn_samples consecutive samples over their
  # threshold (the same rule SampleProcessMemoryJob reports on).
  def self.high_memory_episodes(metrics)
    needed = ProcessMemory.warn_samples
    metrics.chunk_while { |a, b| a.over_threshold? == b.over_threshold? }
      .count { |run| run.first.over_threshold? && run.size >= needed }
  end

  # How often the boot time changed between consecutive samples.
  def self.restarts(metrics)
    boots = metrics.filter_map(&:booted_at)
    boots.each_cons(2).count { |a, b| a != b }
  end
  private_class_method :high_memory_episodes, :restarts
end
