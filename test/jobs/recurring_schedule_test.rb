require "test_helper"
require "fugit"

class RecurringScheduleTest < ActiveSupport::TestCase
  setup do
    @config = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
    @production = @config.fetch("production")
  end

  test "recurring.yml is valid YAML with a production key" do
    assert @config.is_a?(Hash)
    assert @production.is_a?(Hash)
    assert @production.size > 0
  end

  test "all expected jobs are present" do
    expected_jobs = %w[
      clear_solid_queue_finished_jobs
      send_day_of_reminder
      send_havent_ordered_reminder
      trim_analytics
      analyze_anomalies
      sample_process_memory
      capture_db_backup
      uptime_check
      archive_email_messages
    ]

    expected_jobs.each do |job|
      assert @production.key?(job), "Missing expected job: #{job}"
    end
  end

  # bin/dev runs bin/jobs, so the development list runs on a laptop that has
  # the production AWS keys and Anthropic key in .env.
  test "development never schedules jobs that reach production or spend money" do
    development = @config.fetch("development")

    %w[capture_db_backup analyze_anomalies uptime_check archive_email_messages].each do |job|
      assert_not development.key?(job), "#{job} must not be scheduled in development"
    end
    classes = development.values.filter_map { |config| config["class"] }
    assert_empty classes & %w[CaptureDbBackupJob AnalyzeAnomaliesJob UptimeCheckJob ArchiveEmailMessagesJob]
    assert_equal %w[clear_solid_queue_finished_jobs send_day_of_reminder send_havent_ordered_reminder
                    trim_analytics sample_process_memory].sort, development.keys.sort
  end

  test "development jobs share production's definitions" do
    development = @config.fetch("development")
    development.each do |name, config|
      assert_equal @production.fetch(name), config, "#{name} differs from production"
    end
  end

  test "the day-of reminder is only scheduled in its 7-11am window" do
    cron = Fugit.parse(@production.fetch("send_day_of_reminder").fetch("schedule"), multi: :fail)
    assert_equal (7..11).to_a, cron.hours
    assert_equal [ 5 ], cron.minutes
  end

  # The activity feed and anomaly report read Solid Queue's finished jobs for
  # the current week and the four before it. Clearing them sooner leaves the
  # older comparison weeks with no job history.
  test "finished jobs are kept for as long as the activity feed compares against" do
    command = @production.fetch("clear_solid_queue_finished_jobs").fetch("command")
    days = command[/finished_before: (\d+)\.days\.ago/, 1]

    assert days, "expected a finished_before: N.days.ago in #{command}"
    # this week + AnomalyDetector's 4 comparison weeks
    assert_operator days.to_i.days, :>=, 5.weeks
  end

  test "all schedules parse as Fugit::Cron" do
    @production.each do |name, config|
      schedule = config["schedule"]
      assert schedule.present?, "#{name} is missing a schedule"

      parsed = Fugit.parse(schedule, multi: :fail)
      assert_instance_of Fugit::Cron, parsed,
        "#{name} schedule '#{schedule}' did not parse as Fugit::Cron (got #{parsed.class}). " \
        "Solid Queue will reject this and the worker will crash."
    end
  end

  test "all jobs with a class reference a valid job class" do
    @production.each do |name, config|
      next unless config["class"]
      klass = config["class"].safe_constantize
      assert klass, "#{name} references unknown class: #{config['class']}"
      assert klass < ApplicationJob, "#{name} class #{config['class']} is not an ApplicationJob"
    end
  end

  # UptimeCheckJob runs ~100×/day — labeling it would drown the recurring-jobs
  # summary, and uptime has its own "== Uptime ==" feed section (missed slots
  # are reported there, so the job can't silently disappear).
  FEED_LABEL_EXEMPT = %w[UptimeCheckJob].freeze

  test "every recurring job class is labeled in the activity feed" do
    @production.each do |name, config|
      klass = config["class"]
      next unless klass
      next if FEED_LABEL_EXEMPT.include?(klass)
      assert ActivityFeed::RECURRING_JOB_LABELS.key?(klass),
        "#{name} (#{klass}) is missing from ActivityFeed::RECURRING_JOB_LABELS — " \
        "the activity feed filters to labeled classes, so this job would be invisible " \
        "in the weekly report and falsely flagged as a missing job"
    end
  end

  test "no two jobs share the same minute to avoid resource contention" do
    minutes_by_job = {}

    @production.each do |name, config|
      parsed = Fugit::Cron.parse(config["schedule"]) || Fugit.parse(config["schedule"], multi: :fail)
      next unless parsed.is_a?(Fugit::Cron)

      mins = parsed.minutes
      next unless mins # e.g. weekly jobs with no specific minute constraint

      minutes_by_job[name] = mins.map(&:to_s)
    end

    # Check for collisions among frequently-running jobs (hourly or more)
    frequent_jobs = minutes_by_job.select do |name, _|
      schedule = @production[name]["schedule"]
      schedule.include?("every hour") || schedule.match?(/^[\d,]+\s/)
    end

    seen_minutes = {}
    frequent_jobs.each do |name, mins|
      mins.each do |min|
        if seen_minutes[min]
          flunk "Minute :#{min} collision between '#{seen_minutes[min]}' and '#{name}'"
        end
        seen_minutes[min] = name
      end
    end
    assert seen_minutes.any?, "Expected at least one frequent job with a parsed minute"
  end
end
