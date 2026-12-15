# Records the RSS of the process tree that runs Solid Queue (ProcessMemory) as
# a `source: "process"` row in dyno_metrics. Works on any host: on Railway that
# tree is Puma with the jobs inside it. (Rows from before the Railway move
# measured Heroku's worker dyno; the old `heroku_log` rows beside them came from
# Heroku's log-runtime-metrics and are kept as history.)
#
# When RSS stays above ProcessMemory.warn_mb for warn_samples samples in a row,
# it reports one HighMemory warning for that episode. Memory has to come back
# under the line before the next episode can be reported.
class SampleProcessMemoryJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "sample_process_memory"

  class HighMemory < StandardError; end

  def perform
    snapshot = ProcessMemory.new.snapshot
    if snapshot.nil?
      Rails.logger.warn("[SampleProcessMemoryJob] Couldn't read process memory (no /proc or ps) — skipping")
      return
    end

    metric = DynoMetric.create!(
      source: DynoMetric::PROCESS,
      dyno: ProcessMemory.label,
      recorded_at: Time.current,
      memory_rss: snapshot.rss_mb,
      memory_total: snapshot.rss_mb,
      memory_threshold: ProcessMemory.warn_mb,
      process_count: snapshot.process_count,
      booted_at: ProcessMemory.booted_at
    )
    report_episode(metric)
  end

  private

  # Reports when this sample completes a run of exactly warn_samples samples
  # over their threshold: the run's earlier samples weren't long enough yet,
  # and later ones belong to an episode that was already reported.
  def report_episode(metric)
    needed = ProcessMemory.warn_samples
    recent = DynoMetric.process_samples.where(dyno: metric.dyno)
      .where(recorded_at: ..metric.recorded_at)
      .order(recorded_at: :desc, id: :desc)
      .limit(needed + 1).to_a

    streak = recent.take_while(&:over_threshold?)
    return unless streak.size == needed

    Rails.error.report(
      HighMemory.new("#{metric.dyno} memory stayed above #{metric.memory_threshold.round}MB for #{needed} samples in a row " \
                     "(now #{metric.memory_rss.round}MB across #{metric.process_count} process#{'es' unless metric.process_count == 1})"),
      handled: true, severity: :warning,
      context: { source: "sample_process_memory", dyno: metric.dyno, rss_mb: metric.memory_rss,
                 threshold_mb: metric.memory_threshold, samples: needed }
    )
  end
end
