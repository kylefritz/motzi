require "open3"

class ActivityFeed
  Event = Struct.new(:timestamp, :category, :action, :description, :details, keyword_init: true)
  Commit = Struct.new(:sha, :short_sha, :summary, :committed_at, :url, :current_week, keyword_init: true)

  RECURRING_JOB_LABELS = {
    "SendDayOfReminderJob" => "Day-of reminder",
    "SendHaventOrderedReminderJob" => "Haven't-ordered reminder",
    "SendWeeklyMenuJob" => "Weekly menu email",
    "AnalyzeAnomaliesJob" => "Anomaly analysis",
    "TrimAnalyticsJob" => "Analytics trim",
    "SampleProcessMemoryJob" => "Memory sample (in-process)",
    "CaptureDbBackupJob" => "DB backup",
    "ArchiveEmailMessagesJob" => "Email log archive (monthly, on the 2nd)",
    "SolidQueue::RecurringJob" => "Cleanup (finished jobs)"
  }.freeze

  MAILER_LABELS = {
    "MenuMailer#weekly_menu_email" => "Weekly menu email",
    "ReminderMailer#havent_ordered_email" => "Haven't-ordered email",
    "ConfirmationMailer#order_email" => "Order email",
    "ReminderMailer#day_of_email" => "Day-of reminder email",
    "ConfirmationMailer#credit_email" => "Credit purchase email",
    "ConfirmationMailer#credits_added_email" => "Credits added email",
    "ConfirmationMailer#claim_order_email" => "Claim order email",
    "ReminderMailer#credit_balance_email" => "Credit balance reminder email",
    "ContactMailer#notify_bakery" => "Contact form email",
    "FeedbackMailer#feedback_received" => "Feedback email (to Kyle)",
    "ChangeRequestMailer#new_request" => "Request for Kyle email",
    "AnomalyMailer#anomaly_report" => "Anomaly report email",
    "BackupAlertMailer#backup_failed" => "Backup failure alert email"
  }.freeze

  def initialize(week_id)
    @week_id = week_id
    @week_start = Time.zone.from_week_id(week_id)
    @week_end = @week_start + 7.days
    # Menus picked up this week, regular first. Matched on pickup days, not on
    # the hand-typed week_id (see Menu.for_pickup_week).
    @menus = Menu.for_pickup_week(week_id).to_a.sort_by { |m| [ m.holiday? ? 1 : 0, m.id ] }
    # Holiday menus picked up in a later week that were active this week.
    # Thanksgiving pre-orders open weeks ahead; without these the feed showed
    # none of that ordering until the holiday week itself. Emails count as
    # activity too: editing an order re-sends its confirmation without making
    # a new order, and those sends still belong in Email Health.
    week = @week_start..@week_end
    active_ids = Order.where(created_at: week).distinct.pluck(:menu_id) |
                 Ahoy::Message.where(sent_at: week).where.not(menu_id: nil).distinct.pluck(:menu_id)
    @preorder_menus = Menu.holiday.where(id: active_ids - @menus.map(&:id)).to_a
  end

  # The menu the week is named after: the first one that isn't an empty draft.
  def primary_menu
    live_menus.first
  end

  def events(verbose: false)
    all = []
    all.concat(activity_events(verbose: verbose))
    all.concat(order_events(verbose: verbose))
    all.concat(credit_events(verbose: verbose))
    all.concat(email_events(verbose: verbose))
    all.concat(recurring_job_events(verbose: verbose))
    all.concat(visit_events(verbose: verbose))
    all.concat(uptime_events)
    all.sort_by(&:timestamp)
  end

  def summary
    events(verbose: false)
  end

  def verbose_events
    events(verbose: true)
  end

  def email_summary
    stats = {}
    feed_menus.each do |menu|
      messages_for(menu).group_by(&:mailer).each do |mailer, messages|
        existing = stats[mailer]
        if existing
          existing[:sent] += messages.size
          existing[:opened] += messages.count { |m| m.opened_at.present? }
          existing[:clicked] += messages.count { |m| m.clicked_at.present? }
        else
          sent = messages.size
          opened = messages.count { |m| m.opened_at.present? }
          clicked = messages.count { |m| m.clicked_at.present? }
          stats[mailer] = {
            label: MAILER_LABELS[mailer] || mailer,
            sent: sent,
            opened: opened,
            clicked: clicked,
            open_rate: sent > 0 ? (opened.to_f / sent * 100).round : 0
          }
        end
      end
    end
    # Recalculate open_rate after merging
    stats.each do |_, s|
      s[:open_rate] = s[:sent] > 0 ? (s[:opened].to_f / s[:sent] * 100).round : 0
    end
    stats
  end

  # Returns a hash: { Date => { action_name => [events] } }
  # for building the grid view. Dates cover the full week (Sun–Sat).
  def daily_grid
    grid = {}
    (0..6).each { |i| grid[(@week_start + i.days).to_date] = {} }

    summary.each do |event|
      date = event.timestamp.to_date
      next unless grid.key?(date)
      grid[date][event.action] ||= []
      grid[date][event.action] << event
    end
    grid
  end

  # Columns shown in the daily grid — only the core metrics.
  # Admin events (menu_created, menu_copied, etc.) appear in the Admin Events panel instead.
  GRID_COLUMNS = %w[daily_visits orders_summary credits_summary email_summary recurring_jobs_summary uptime_summary].freeze

  def grid_columns
    actions = summary.map(&:action).uniq
    GRID_COLUMNS & actions
  end

  GRID_COLUMN_LABELS = {
    "daily_visits" => "Visitors",
    "orders_summary" => "Orders",
    "credits_summary" => "Credits",
    "email_summary" => "Emails",
    "recurring_jobs_summary" => "Recurring Jobs",
    "uptime_summary" => "Uptime"
  }.freeze

  def headline_metrics(lookback: 4)
    comparison = comparison_snapshot(lookback: lookback)
    current = comparison[:current]
    average = comparison[:average]

    [
      metric_card("Orders", current[:orders], nil, compare_metric(current[:orders], average[:orders], "vs avg")),
      metric_card("Items", current[:items], nil, compare_metric(current[:items], average[:items], "vs avg")),
      metric_card("Visitors", current[:visits], nil, compare_metric(current[:visits], average[:visits], "vs avg")),
      metric_card("Credits", current[:credit_credits], "credits sold", compare_metric(current[:credit_credits], average[:credit_credits], "vs avg"))
    ]
  end

  def comparison_snapshot(lookback: 4)
    current = comparable_totals
    previous = prior_week_ids(lookback).map { |wid| self.class.new(wid).send(:comparable_totals, day_index: comparison_day_index) }
    samples = previous.size.nonzero? || 1

    {
      label: comparison_label,
      current: current,
      previous: previous,
      average: average_totals(previous, samples)
    }
  end

  def git_commits(limit: 8)
    commits = github_commits
    commits = local_git_commits if commits.empty?
    commits.last(limit)
  end

  def to_text(verbose: false, header: true)
    week_end = @week_start + 6.days
    lines = []

    if header
      today = Time.zone.today
      days_elapsed = [ (today - @week_start.to_date).to_i, 7 ].min.clamp(0, 7)
      lines << "Activity Feed: #{@week_id} (#{@week_start.strftime('%A %-m/%-d')} — #{week_end.strftime('%A %-m/%-d/%Y')})"
      lines << "Today: #{today.strftime('%A %-m/%-d/%Y')} — #{days_elapsed}/7 days elapsed (#{((days_elapsed / 7.0) * 100).round}% through the week)"
      lines << "=" * 40
      lines << ""

      lines << menu_context_text
      lines << ""
      lines << orders_by_day_text
      lines << ""
      commits = git_commits_text
      if commits
        lines << commits
        lines << ""
      end
      memory = memory_metrics_text
      if memory
        lines << memory
        lines << ""
      end
      errors = error_events_text
      if errors
        lines << errors
        lines << ""
      end
      rejected = rejected_requests_text
      if rejected
        lines << rejected
        lines << ""
      end
      failed_jobs = failed_jobs_text
      if failed_jobs
        lines << failed_jobs
        lines << ""
      end
      uptime = uptime_text
      if uptime
        lines << uptime
        lines << ""
      end
    end

    es = email_summary
    if es.any?
      lines << "== Email Health =="
      MAILER_LABELS.each do |mailer, _|
        next unless es[mailer]
        s = es[mailer]
        parts = [ "#{s[:sent]} sent", "#{s[:opened]} opened (#{s[:open_rate]}%)" ]
        parts << "#{s[:clicked]} clicked" if s[:clicked] > 0
        lines << "#{s[:label]}: #{parts.join(', ')}"
      end
      # Any mailers not in MAILER_LABELS
      es.each do |mailer, s|
        next if MAILER_LABELS.key?(mailer)
        parts = [ "#{s[:sent]} sent", "#{s[:opened]} opened (#{s[:open_rate]}%)" ]
        parts << "#{s[:clicked]} clicked" if s[:clicked] > 0
        lines << "#{s[:label]}: #{parts.join(', ')}"
      end
      lines << deliverability_text
      lines << rapid_duplicate_summary_text
      lines << ""
    elsif header
      # Said out loud, so a week with nothing sent yet doesn't read as a
      # section that went missing.
      lines << "== Email Health =="
      lines << "No emails recorded for this week's menus."
      lines << ""
    end

    evts = events(verbose: verbose)
    lines << "== Events =="
    evts.each do |e|
      ts = e.timestamp.strftime("%-m/%d %l:%M%P").strip
      lines << "[#{ts}] [#{e.category}] #{e.description}"
    end
    lines << ""
    lines << "#{evts.size} events"

    lines.join("\n")
  end

  private

  GITHUB_REPO = "kylefritz/motzi"

  def feed_menus
    @menus + @preorder_menus
  end

  def preorder?(menu)
    @preorder_menus.include?(menu)
  end

  # This week's menus minus empty drafts (a blank menu someone started and
  # abandoned). If a draft is all there is, it stays: an unpublished menu is
  # worth seeing.
  def live_menus
    @live_menus ||= @menus.reject(&:draft?).presence || @menus
  end

  # A pre-order menu contributes only what happened this week; the feed for
  # its own pickup week carries the whole menu.
  def orders_for(menu)
    preorder?(menu) ? menu.orders.where(created_at: @week_start..@week_end) : menu.orders
  end

  def messages_for(menu)
    preorder?(menu) ? menu.messages.where(sent_at: @week_start..@week_end) : menu.messages
  end

  def day_label(time)
    time.strftime("%a %-m/%-d")
  end

  def metric_card(label, value, detail, delta)
    {
      label: label,
      value: value,
      detail: detail,
      delta: delta[:text],
      delta_tooltip: delta[:tooltip],
      tone: delta[:tone]
    }
  end

  def compare_metric(current, average, suffix)
    return { text: "No comparison yet", tone: :muted, tooltip: nil } if average.to_f.zero?

    change = percent_change(current, average)
    tone =
      if change <= -20
        :danger
      elsif change <= -8
        :warning
      elsif change >= 20
        :ok
      else
        :muted
      end

    lookback = 4
    day_label = current_week? ? "through #{Time.zone.today.strftime('%a %-m/%-d')}" : "full week"
    tooltip = "Avg: #{average} (#{lookback}-week avg, #{day_label})"

    { text: "#{format_change(change)} #{suffix}", tone: tone, tooltip: tooltip }
  end

  def percent_change(current, average)
    return 0 if average.to_f.zero?

    (((current.to_f - average.to_f) / average.to_f) * 100).round
  end

  def format_change(change)
    "#{change.positive? ? '+' : ''}#{change}%"
  end

  def comparison_day_index
    return 6 unless current_week?

    [ (Time.zone.today - @week_start.to_date).to_i, 6 ].min
  end

  def comparison_label
    current_week? ? "through #{Time.zone.today.strftime('%a %-m/%-d')} so far" : "for the full week"
  end

  def current_week?
    Time.zone.today.between?(@week_start.to_date, (@week_end - 1.day).to_date)
  end

  def prior_week_ids(count)
    (1..count).map { |i| (@week_start - i.weeks).week_id }
  end

  def comparable_totals(day_index: comparison_day_index)
    cutoff_date = (@week_start + day_index.days).to_date
    build_totals(summary.select do |event|
      event_date = event.timestamp.to_date
      event_date >= @week_start.to_date && event_date <= cutoff_date
    end)
  end

  def average_totals(previous, samples)
    {
      orders: average_for(previous, :orders, samples),
      items: average_for(previous, :items, samples),
      visitors: average_for(previous, :visitors, samples),
      visits: average_for(previous, :visits, samples),
      credit_purchases: average_for(previous, :credit_purchases, samples),
      credit_credits: average_for(previous, :credit_credits, samples),
      emails_sent: average_for(previous, :emails_sent, samples),
      emails_opened: average_for(previous, :emails_opened, samples),
      email_open_rate: average_for(previous, :email_open_rate, samples),
      job_runs: average_for(previous, :job_runs, samples),
      anomaly_jobs: average_for(previous, :anomaly_jobs, samples),
      incomplete_jobs: average_for(previous, :incomplete_jobs, samples)
    }
  end

  def average_for(previous, key, samples)
    (previous.sum { |row| row[key].to_f } / samples).round
  end

  def build_totals(events)
    orders = events.select { |event| event.action == "orders_summary" }
    visits = events.select { |event| event.action == "daily_visits" }
    credits = events.select { |event| event.action == "credits_summary" }
    emails = events.select { |event| event.action == "email_summary" }
    jobs = events.select { |event| event.action == "recurring_jobs_summary" }

    sent = emails.sum { |event| event.details[:sent].to_i }
    opened = emails.sum { |event| event.details[:opened].to_i }
    anomaly_jobs = jobs.select { |event| event.details[:class_name] == "AnalyzeAnomaliesJob" }

    {
      orders: orders.sum { |event| event.details[:count].to_i },
      items: orders.sum { |event| event.details[:item_count].to_i },
      visitors: visits.sum { |event| event.details[:unique].to_i },
      visits: visits.sum { |event| event.details[:visits].to_i },
      credit_purchases: credits.sum { |event| event.details[:count].to_i },
      credit_credits: credits.sum { |event| event.details[:total_credits].to_i },
      emails_sent: sent,
      emails_opened: opened,
      email_open_rate: sent.positive? ? ((opened.to_f / sent) * 100).round : 0,
      job_runs: jobs.sum { |event| event.details[:finished].to_i },
      anomaly_jobs: anomaly_jobs.sum { |event| event.details[:total].to_i },
      incomplete_jobs: jobs.sum { |event| event.details[:total].to_i - event.details[:finished].to_i }
    }
  end

  def git_commits_text
    commits = git_commits(limit: 50)
    return nil if commits.empty?

    lines = [ "== Code Changes ==" ]
    commits.reverse_each do |commit|
      lines << "  #{commit.committed_at.strftime('%-m/%-d')} #{commit.short_sha} #{commit.summary}" if commit.current_week
    end
    lines.join("\n")
  end

  # Operator-resolved events (resolved_at set via /admin/error_events) are
  # excluded so triaged errors stop being re-reported week after week. A
  # fingerprint resurfaces only if new, unresolved occurrences arrive.
  def error_events_text
    # Production events only — the local DB also accumulates development
    # events from eval runs and admin browsing, which must not leak into
    # the feed (the report is about the production app).
    scope = ErrorEvent.where(occurred_at: @week_start..@week_end, environment: "production")
    resolved_count = scope.where.not(resolved_at: nil).count
    # Browser-reported 4xx rejections are listed in rejected_requests_text.
    open_scope = scope.where(resolved_at: nil).failures

    groups = open_scope
      .group(:fingerprint)
      .select(
        "fingerprint",
        "COUNT(*) AS event_count",
        "MAX(id) AS latest_id",
        "MAX(occurred_at) AS last_seen",
        "MIN(occurred_at) AS first_seen",
        "MAX(source) AS source",
        "MAX(error_class) AS error_class",
        "COUNT(DISTINCT user_id) AS member_count"
      )
      .order(Arel.sql("COUNT(*) DESC, MAX(occurred_at) DESC"))
      .limit(15)
      .to_a

    excluded_note = "#{resolved_count} resolved event#{'s' unless resolved_count == 1} excluded"
    if groups.empty?
      return nil if resolved_count.zero?
      return "== Application Errors ==\n  0 unresolved events (#{excluded_note} — operator marked these triaged)"
    end

    total = open_scope.count
    by_source = open_scope.group(:source).count
    source_summary = %w[server browser job].filter_map { |s| "#{by_source[s] || 0} #{s}" }.join(" / ")
    source_summary += "; #{excluded_note}" if resolved_count.positive?

    latest_events = ErrorEvent.where(id: groups.map(&:latest_id)).index_by(&:id)
    recurred = ErrorEvent.where(fingerprint: groups.map(&:fingerprint)).where.not(resolved_at: nil).distinct.pluck(:fingerprint).to_set
    prior_counts = ErrorEvent
      .where(fingerprint: groups.map(&:fingerprint), occurred_at: (@week_start - 4.weeks)...@week_start)
      .group(:fingerprint).count

    lines = [ "== Application Errors (#{total} events: #{source_summary}) ==" ]
    known = []
    groups.each do |g|
      latest = latest_events[g.latest_id]
      prior = prior_counts[g.fingerprint].to_i
      members = "#{g.member_count} signed-in member#{'s' unless g.member_count == 1}"
      last_seen = g.last_seen.strftime("%-m/%d %l:%M%P").strip
      tags = []
      tags << " [NEW this week — not seen in prior 4 weeks]" if prior.zero?
      tags << " [recurred after resolve]" if recurred.include?(g.fingerprint)
      # Ten or more, and over twice the previous four weeks combined: a known
      # error that has changed character and deserves a fresh look.
      tags << " [SPIKE — #{g.event_count} this week vs #{prior} in the prior 4 weeks]" if prior.positive? && g.event_count >= 10 && g.event_count > prior * 2

      # An error the reader has already been told about, at its usual rate,
      # gets one line. Printed in full every night, these were copied into
      # every report as a standing backlog (53 of 57 reports, fall 2026).
      if tags.empty?
        known << "  [#{g.source}] #{g.error_class} ×#{g.event_count} this week, #{prior} in the prior 4 weeks (#{members}; id #{latest&.id})"
        next
      end

      message = latest&.message.to_s.lines.first&.strip
      message = message[0, 160] + "…" if message && message.length > 160
      top_frame = latest&.backtrace.to_s.lines.find { |l| l.include?("/app/") }&.strip
      lines << "  [#{g.source}] #{g.error_class} ×#{g.event_count} (last #{last_seen}, #{members})#{tags.join}"
      lines << "    msg: #{message}" if message.present?
      lines << "    at:  #{top_frame}" if top_frame.present?
      lines << "    url: #{latest.http_method} #{latest.url}".rstrip if latest&.url.present?
      lines << "    id:  #{latest.id} (fingerprint #{g.fingerprint})" if latest
    end

    if known.any?
      lines << "  Known from earlier weeks, at their usual rate (already reported; open list at /admin/error_events):"
      lines.concat(known)
    end
    lines.join("\n")
  end

  # Browser reports of 4xx responses (#363) — the server rejected the request
  # on purpose, most often a Stripe card decline at checkout. Kept out of
  # Application Errors so shopper-side validation doesn't read as a growing
  # failure, but still counted here so a spike stays visible.
  def rejected_requests_text
    events = ErrorEvent.rejected_requests
      .where(occurred_at: @week_start..@week_end, environment: "production", resolved_at: nil)
      .order(:occurred_at)
      .to_a
    return nil if events.empty?

    lines = [ "== Rejected Requests (#{events.size} browser 4xx response#{'s' unless events.size == 1} — validation such as card declines, not app failures) ==" ]
    events
      .group_by { |e| [ e.context["kind"], e.context["status"], e.context["message"] ] }
      .sort_by { |_, group| -group.size }
      .first(10)
      .each do |(kind, status, message), group|
        members = group.filter_map(&:user_id).uniq.size
        line = "  #{kind || 'request'} #{status} ×#{group.size} (#{members} member#{'s' unless members == 1}, last #{group.last.occurred_at.strftime('%-m/%d %l:%M%P').strip})"
        line += " — #{message.to_s[0, 160]}" if message.present?
        lines << line
      end
    lines.join("\n")
  end

  # Who delivered this week's mail, from our own log (Ahoy::Message#provider,
  # every mailer, not just this week's menus). Two numbers matter: mail a
  # backup had to send because the main service refused it, and members
  # skipped because their address bounced or marked us as spam
  # (HttpsMailDelivery).
  def deliverability_text
    counts = Ahoy::Message.where(sent_at: @week_start..@week_end).group(:provider).count
    skipped = counts.delete("suppressed").to_i
    unknown = counts.delete(nil).to_i
    sent = counts.sort_by { |_, n| -n }.map { |provider, n| "#{n} through #{provider == "sendgrid" ? "SendGrid" : provider.capitalize}" }
    sent << "#{unknown} with no service recorded" if unknown.positive?

    "Delivery (all mail this week): #{sent.join(', ').presence || 'none sent'}; " \
      "#{skipped} skipped (address bounced or marked us as spam)"
  end

  # An explicit count (even "0 failed jobs") so the analysis never has to
  # speculate about silent job failures it can't verify.
  def failed_jobs_text
    return nil unless defined?(SolidQueue::FailedExecution)

    failures = SolidQueue::FailedExecution.includes(:job).where(created_at: @week_start..@week_end).order(:created_at).to_a
    lines = [ "== Failed Jobs (solid_queue_failed_executions) ==" ]
    if failures.empty?
      lines << "  0 failed jobs this week"
    else
      lines << "  #{failures.size} failed job#{'s' unless failures.size == 1} this week:"
      failures.each do |failure|
        detail = failure.error.present? ? [ failure.exception_class, failure.message.to_s.lines.first&.strip ].compact.join(": ") : "(no error details)"
        lines << "  #{failure.created_at.strftime('%-m/%d %l:%M%P').strip} #{failure.job&.class_name}: #{detail}"
      end
    end
    lines.join("\n")
  end

  # Scheduled probe results (UptimeCheckJob). Missed slots are reported
  # because they're the inverse signal: if the whole app was down, the worker
  # couldn't record its own failures — a gap in the data IS the outage. The
  # expected-slot window starts at the target's first-ever check so weeks
  # before the feature shipped (or a mid-week deploy of it) don't read as
  # missed slots.
  def uptime_text
    summary = UptimeCheck.summary_for_period(@week_start, @week_end)
    window_end = [ @week_end, Time.current ].min

    # Iterate every target that has EVER recorded a check before this window
    # ends — not just targets with checks this week. A monitored target with
    # zero checks all week is the loudest possible signal (the worker or the
    # whole app was down) and must not silently drop out of the report.
    first_checks = UptimeCheck.group(:target).minimum(:checked_at)
      .select { |_target, first| first <= window_end }
    return nil if first_checks.empty?

    lines = [ "== Uptime (scheduled probes) ==" ]
    first_checks.sort.each do |target, first_check|
      stats = summary[target]
      window_start = [ @week_start, first_check ].max
      expected = UptimeSchedule.expected_checks(target, window_start..window_end)

      if stats.nil?
        next if expected.zero? # nothing was due (e.g. week not started yet)
        lines << "  #{target}: NO CHECKS RECORDED — #{expected} expected slots all missed (worker or whole app may have been down)"
        next
      end

      missed = [ expected - stats[:checks], 0 ].max
      parts = [ "#{stats[:pct_up]}% up (#{stats[:up_count]}/#{stats[:checks]} checks)" ]
      parts << "#{missed} missed slot#{'s' unless missed == 1}" if missed.positive?
      parts << "avg #{stats[:avg_latency_ms]}ms, max #{stats[:max_latency_ms]}ms" if stats[:avg_latency_ms]
      lines << "  #{target}: #{parts.join(' — ')}"

      stats[:failures].first(10).each do |failure|
        lines << "    FAIL #{failure.checked_at.strftime('%-m/%d %l:%M%P').strip}: GET #{failure.url} → #{failure.failure_detail}"
      end
    end
    return nil if lines.size == 1

    lines.join("\n")
  end

  # One summary event per day (all targets combined) for the daily grid.
  def uptime_events
    checks = UptimeCheck.for_period(@week_start..@week_end).order(:checked_at)
    checks.group_by { |c| c.checked_at.in_time_zone.to_date }.map do |date, rows|
      up_count = rows.count(&:up)
      failures = rows.size - up_count
      pct = (up_count.to_f / rows.size * 100).round
      description = if failures.zero?
        "Uptime: 100% (#{rows.size} checks)"
      else
        "Uptime: #{pct}% (#{failures} of #{rows.size} checks failed)"
      end
      Event.new(
        timestamp: date.in_time_zone,
        category: "system",
        action: "uptime_summary",
        description: description,
        details: { source: "uptime_checks", date: date.to_s, checks: rows.size, up: up_count, failures: failures, pct: pct }
      )
    end
  end

  # Log lines the scraper picks up because they contain "error" but that say
  # nothing about the app: routine R14 swap warnings, bots asking for paths we
  # never had, and INFO-level request logs (the browser error reporter's own
  # POSTs, which error_events already records properly).
  LOG_NOISE = [ "R14", "ActionController::RoutingError", "INFO -- :" ].freeze

  def memory_metrics_text
    summary = DynoMetric.summary_for_period(@week_start, @week_end)
    return nil if summary.empty?

    # R14 (soft quota, the dyno swaps and keeps running) is left out on purpose.
    # It is routine here, and its week-to-date count kept being read as a
    # growing memory crisis. R15 is the dyno being killed, and is the one that
    # matters.
    lines = [ "== App Memory ==" ]
    all_errors = []
    summary.sort_by { |series, _| series }.each do |series, stats|
      lines << if stats[:source] == DynoMetric::PROCESS
        "  #{series}: #{process_memory_text(stats)}"
      else
        "  #{series}: #{heroku_memory_text(stats)}"
      end
      all_errors.concat(stats[:errors].reject { |e| LOG_NOISE.any? { |noise| e.include?(noise) } }) if stats[:errors].any?
    end
    if all_errors.any?
      lines << ""
      lines << "== Application Errors (from Heroku logs) =="
      all_errors.uniq.first(10).each { |e| lines << "  #{e}" }
    end
    lines.join("\n")
  end

  # Heroku log-runtime-metrics (dyno names like web.1, worker.1).
  def heroku_memory_text(stats)
    parts = [ "avg #{stats[:avg_memory_total]}MB", "max #{stats[:max_memory_total]}MB" ]
    parts << "(quota #{stats[:memory_quota]}MB)" if stats[:memory_quota]
    kills = stats[:total_r15].to_i
    kill_label = kills.zero? ? "no R15 kills" : "#{kills} R15 KILL#{'S' unless kills == 1} (dyno terminated)"
    "#{parts.join(' / ')} — #{kill_label}"
  end

  # In-process samples: RSS of the app's process tree, any host.
  def process_memory_text(stats)
    processes = stats[:max_process_count].to_i
    text = "avg #{stats[:avg_memory_total]}MB / max #{stats[:max_memory_total]}MB RSS"
    text += " across #{processes} process#{'es' unless processes == 1}" if processes.positive?
    text += " (warns above #{stats[:memory_threshold]}MB)" if stats[:memory_threshold]
    episodes = stats[:high_memory_episodes].to_i
    episode_label = if episodes.zero?
      "no high-memory episodes"
    else
      "#{episodes} HIGH-MEMORY EPISODE#{'S' unless episodes == 1} (over the line #{ProcessMemory.warn_samples}+ samples in a row)"
    end
    restarts = stats[:restarts].to_i
    "#{text} — #{episode_label}, #{restarts} restart#{'s' unless restarts == 1}"
  end

  # The repo is public, so this needs no token (one that expired left the
  # nightly report without commits). GitHub allows 60 such requests an hour.
  def github_commits
    require "octokit" # not loaded at boot (Gemfile: require: false)
    # access_token: nil, or Octokit would pick up a token from the environment
    client = Octokit::Client.new(access_token: nil)
    client.commits(GITHUB_REPO, sha: "master", since: (@week_start - 4.weeks).iso8601, until: @week_end.iso8601).map do |commit|
      build_commit(
        sha: commit.sha,
        summary: commit.commit.message.lines.first&.strip,
        committed_at: commit.commit.author.date,
        url: commit.respond_to?(:html_url) ? commit.html_url : nil
      )
    end.reverse
  rescue Octokit::Error => e
    Rails.logger.warn "[ActivityFeed] GitHub API error: #{e.message}"
    []
  rescue Faraday::Error => e
    # Connection failures and timeouts aren't Octokit::Error. Commit history is
    # nice to have; it must not fail the nightly analysis or the admin feed.
    Rails.logger.warn "[ActivityFeed] GitHub unreachable: #{e.class}: #{e.message}"
    Rails.error.report(e, handled: true, severity: :warning, context: { source: "activity_feed_github_commits" })
    []
  end

  def local_git_commits
    return [] unless Rails.root.join(".git").exist?

    stdout, status = Open3.capture2(
      "git", "-C", Rails.root.to_s, "log", "master",
      "--since=#{(@week_start - 4.weeks).iso8601}",
      "--until=#{@week_end.iso8601}",
      "--pretty=format:%H%x1f%aI%x1f%s"
    )
    return [] unless status.success?

    stdout.lines.map do |line|
      sha, committed_at, summary = line.strip.split("\u001f", 3)
      next if sha.blank? || committed_at.blank? || summary.blank?

      build_commit(
        sha: sha,
        summary: summary,
        committed_at: Time.zone.parse(committed_at),
        url: "https://github.com/#{GITHUB_REPO}/commit/#{sha}"
      )
    end.compact
  rescue StandardError => e
    Rails.logger.warn "[ActivityFeed] Local git history unavailable: #{e.message}"
    []
  end

  def build_commit(sha:, summary:, committed_at:, url:)
    Commit.new(
      sha: sha,
      short_sha: sha.first(7),
      summary: summary,
      committed_at: committed_at.in_time_zone,
      url: url,
      current_week: committed_at.to_date >= @week_start.to_date
    )
  end

  # Lists every item on each menu so the analysis can check ordered items
  # against what was actually offered (#363: without the list, the report
  # claimed on-menu marketplace items were "not on the published menu").
  def menu_context_text
    ActiveRecord::Associations::Preloader.new(records: feed_menus, associations: [ :pickup_days, { menu_items: :item } ]).call

    lines = [ "== Menu Context ==" ]
    @menus.each do |menu|
      name = menu.name.presence || "(untitled)"
      if menu.draft? && live_menus != @menus
        lines << "Draft menu (ignore): #{name} — an empty placeholder with no items, no orders, never emailed. It is not this week's menu."
        next
      end

      lines << "#{menu.holiday? ? 'Holiday menu' : 'Menu'}: #{name}"
      lines << "  Draft: no items, no orders, never emailed." if menu.draft?
      pickups = menu.pickup_days.sort_by(&:pickup_at)
      lines << "  Pickup: #{pickups.map { |pd| day_label(pd.pickup_at) }.join(', ')}" if pickups.any?
      if menu.week_id != @week_id
        lines << "  Filed in admin under week #{menu.week_id}, but it is picked up this week, so this is this week's menu. " \
                 "Admin events for it are logged under #{menu.week_id}."
      end
      lines.concat(menu_notes_and_items(menu))
    end

    @preorder_menus.each do |menu|
      pickups = menu.pickup_days.sort_by(&:pickup_at)
      lines << "Holiday pre-order menu (open for orders now, picked up in a later week): #{menu.name}"
      lines << "  Pickup: #{pickups.map { |pd| day_label(pd.pickup_at) }.join(', ')} (week #{menu.week_id})" if pickups.any?
      deadline = pickups.map(&:order_deadline_at).compact.max
      lines << "  Ordering closes: #{deadline.strftime('%a %-m/%-d %l:%M%P').squish}" if deadline
      lines << "  Holiday menus have no menu email of their own; the bakers announce them in the weekly menu's note. " \
               "Pre-orders trickle in over several weeks and are counted separately from the weekly menu."
      lines.concat(menu_notes_and_items(menu))
    end
    lines.join("\n")
  end

  def menu_notes_and_items(menu)
    lines = []
    lines << "  Baker's note: #{menu.subscriber_note}" if menu.subscriber_note.present?
    lines << "  Menu note: #{menu.menu_note}" if menu.menu_note.present?
    lines << "  Day-of note: #{menu.day_of_note}" if menu.day_of_note.present?
    item_names = menu.sorted_menu_items.filter_map { |mi| mi.item&.name }
    lines << "  Items (#{item_names.size}): #{item_names.join(', ')}" if item_names.any?
    lines
  end

  def orders_by_day_text
    today = Time.zone.today
    lines = [ "== Orders by Day ==" ]
    total_orders = 0
    total_items = 0
    all_orders = []

    live_menus.each do |menu|
      lines << "  #{menu.name}:" if live_menus.size > 1
      by_day = menu.orders.includes(:user, order_items: :item).where(created_at: @week_start..@week_end)
                   .group_by { |o| o.created_at.to_date }

      (0..6).each do |i|
        date = (@week_start + i.days).to_date
        daily_orders = by_day[date] || []
        count = daily_orders.size
        items = daily_orders.sum { |o| o.order_items.size }
        total_orders += count
        total_items += items
        all_orders.concat(daily_orders)
        day_label = date.strftime("%a %-m/%-d")

        if date > today
          lines << "  #{day_label}: (upcoming)"
        elsif date == today
          lines << "  #{day_label}: #{count} orders (#{items} items) (today, still in progress)"
        else
          lines << "  #{day_label}: #{count} orders (#{items} items)"
        end
      end
    end

    lines << "  Total so far: #{total_orders} orders (#{total_items} items)"

    # Orders for these menus that landed before the week began: the hours after
    # the weekend menu email, or weeks of pre-orders for a holiday menu.
    early = live_menus.sum { |menu| menu.orders.where(created_at: ...@week_start).count }
    lines << "  Plus #{early} placed before this week began (after the menu email, or as earlier holiday pre-orders)" if early.positive?

    preorder_names = {}
    @preorder_menus.each do |menu|
      orders = orders_for(menu).includes(:user, order_items: :item).order(:created_at).to_a
      pickup = menu.pickup_days.map(&:pickup_at).min
      lines << ""
      lines << "== Holiday Pre-orders: #{menu.name}#{" (pickup #{day_label(pickup)})" if pickup} =="
      orders.group_by { |o| o.created_at.to_date }.sort.each do |date, daily|
        lines << "  #{day_label(date)}: #{daily.size} orders (#{daily.sum { |o| o.order_items.size }} items)"
      end
      lines << "  This week: #{orders.size} orders (#{orders.sum { |o| o.order_items.size }} items). " \
               "#{menu.orders.count} since pre-orders opened."
      lines << "  These are on top of the weekly menu's orders above. Don't add them to weekly order volume or compare them with it."
      orders.each { |o| preorder_names[o.id] = menu.name }
      all_orders.concat(orders)
    end

    if all_orders.any?
      lines << ""
      lines << "== Order Details (check for unusual items or quantities) =="
      all_orders.sort_by(&:created_at).each do |order|
        tag = preorder_names[order.id] ? " [pre-order: #{preorder_names[order.id]}]" : ""
        lines << "  #{order.user.name}: #{order.item_list}#{tag}"
      end
    end

    lines.join("\n")
  end

  def activity_events(verbose: false)
    # A menu filed under another week logs its admin events under that week.
    # Take only this week's menus' events from there: the rest of that week
    # (credit adjustments, another menu) belongs to its own report.
    scope = ActivityEvent.where(week_id: @week_id)
    other_weeks = @menus.map(&:week_id).uniq - [ @week_id ]
    if other_weeks.any?
      scope = scope.or(
        ActivityEvent.where(week_id: other_weeks)
                     .where("metadata->>'menu_id' IN (?)", @menus.map { |m| m.id.to_s })
      )
    end
    scope.order(:created_at).map do |ae|
      desc = ae.description
      desc = "#{desc} #{ae.metadata.to_json}" if verbose && ae.metadata.present? && ae.metadata != {}
      Event.new(
        timestamp: ae.created_at,
        category: "admin",
        action: ae.action,
        description: desc,
        details: { source: "activity_event", id: ae.id }
      )
    end
  end

  def order_events(verbose: false)
    events = []
    feed_menus.each do |menu|
      orders = orders_for(menu).includes(:user, order_items: :item)
      preorder = preorder?(menu)

      if verbose
        orders.each do |order|
          events << Event.new(
            timestamp: order.created_at,
            category: "customer",
            action: "order_placed",
            description: "#{order.user.name} #{preorder ? "pre-ordered from #{menu.name}" : 'ordered'}: #{order.item_list}",
            details: { source: "order", id: order.id, menu_id: menu.id }
          )
        end

        # Order edits via PaperTrail
        order_ids = orders.map(&:id)
        if order_ids.any?
          PaperTrail::Version.where(item_type: "Order", item_id: order_ids, event: "update").each do |version|
            events << Event.new(
              timestamp: version.created_at,
              category: "customer",
              action: "order_edited",
              description: "Order ##{version.item_id} edited",
              details: { source: "paper_trail", id: version.id }
            )
          end
        end
      else
        orders.group_by { |o| o.created_at.to_date }.each do |date, daily_orders|
          item_count = daily_orders.sum { |o| o.order_items.size }
          events << Event.new(
            timestamp: daily_orders.last.created_at,
            category: "customer",
            action: "orders_summary",
            description: "#{daily_orders.size} #{preorder ? 'holiday pre-orders' : 'orders'} placed for #{menu.name} (#{item_count} items)",
            details: { source: "orders", menu_id: menu.id, count: daily_orders.size, item_count: item_count, date: date.to_s, preorder: preorder }
          )
        end
      end
    end
    events
  end

  def credit_events(verbose: false)
    events = []
    purchases = CreditItem.bought.where(created_at: @week_start..@week_end).includes(:user)

    if verbose
      purchases.each do |ci|
        events << Event.new(
          timestamp: ci.created_at,
          category: "customer",
          action: "credit_purchased",
          description: "#{ci.user.name} purchased #{ci.quantity} credits ($#{'%.2f' % ci.stripe_charge_amount})",
          details: { source: "credit_item", id: ci.id }
        )
      end
    else
      purchases.group_by { |ci| ci.created_at.to_date }.each do |date, daily|
        total_credits = daily.sum(&:quantity)
        total_dollars = daily.sum(&:stripe_charge_amount) # stored in dollars
        events << Event.new(
          timestamp: daily.last.created_at,
          category: "customer",
          action: "credits_summary",
          description: "#{daily.size} purchases (#{total_credits} credits, $#{'%.2f' % total_dollars})",
          details: { source: "credit_items", count: daily.size, total_credits: total_credits, date: date.to_s }
        )
      end
    end
    events
  end

  def recurring_job_events(verbose: false)
    events = []
    return events unless defined?(SolidQueue::Job)

    jobs = SolidQueue::Job.where(created_at: @week_start..@week_end)
      .where(class_name: RECURRING_JOB_LABELS.keys)
      .order(:created_at)

    if verbose
      jobs.each do |job|
        label = RECURRING_JOB_LABELS[job.class_name] || job.class_name
        status = job.finished? ? "completed" : "running"
        events << Event.new(
          timestamp: job.created_at,
          category: "system",
          action: "recurring_job",
          description: "#{label} #{status}",
          details: { source: "solid_queue", id: job.id, class_name: job.class_name }
        )
      end
    else
      jobs.group_by { |j| [ j.class_name, j.created_at.to_date ] }.each do |(class_name, date), day_jobs|
        label = RECURRING_JOB_LABELS[class_name] || class_name
        finished = day_jobs.count(&:finished?)
        # The report is written from inside an AnalyzeAnomaliesJob, so the
        # newest one is always unfinished. Don't let it read as a stuck job.
        running_now = class_name == "AnalyzeAnomaliesJob" ? day_jobs.count { |j| !j.finished? && j.created_at > 1.hour.ago } : 0
        failed = day_jobs.size - finished - running_now
        desc = "#{label}: #{finished} runs"
        desc += " (#{failed} incomplete)" if failed > 0
        desc += " (plus the run writing this report)" if running_now > 0
        events << Event.new(
          timestamp: day_jobs.last.created_at,
          category: "system",
          action: "recurring_jobs_summary",
          description: desc,
          details: { source: "solid_queue", class_name: class_name, total: day_jobs.size, finished: finished, date: date.to_s }
        )
      end
    end
    events
  end

  def visit_events(verbose: false)
    events = []
    visits = Ahoy::Visit.where(started_at: @week_start..@week_end)

    # started_at is stored UTC; bucket by the app time zone's date, otherwise
    # evening visits (8pm+ ET) spill into a tiny next-day UTC bucket.
    local_date = Arel.sql(
      ActiveRecord::Base.sanitize_sql(
        [ "(started_at AT TIME ZONE 'UTC' AT TIME ZONE ?)::date", Time.zone.tzinfo.identifier ]
      )
    )
    daily = visits.group(local_date)
    daily_visits = daily.count
    daily_unique = daily.distinct.count(:visitor_token)

    daily_visits.sort.each do |date, count|
      unique = daily_unique[date] || 0
      partial = date == Time.zone.today
      description = "#{unique} unique visitors (#{count} visits)"
      description += " — partial day, still counting" if partial
      events << Event.new(
        timestamp: date.in_time_zone,
        category: "traffic",
        action: "daily_visits",
        description: description,
        details: { source: "ahoy_visits", date: date.to_s, visits: count, unique: unique, partial: partial }
      )
    end
    events
  end

  # Two ConfirmationMailer sends for the same order within this window are
  # suspicious — a member can't realistically re-edit their order that fast.
  # Longer gaps are edits.
  CONFIRMATION_DUP_WINDOW = 120 # seconds

  # Yields sub-2-minute confirmation pairs for the same order. Pairs are keyed
  # on [user_id, order_id] (#363): a member who places two separate orders a
  # minute apart (e.g. a card-paid specials order plus a credit order) gets two
  # legitimate confirmations, not a double send.
  #
  # Messages sent before ahoy_messages.order_id existed (#343, 2026-07-13) have
  # a nil order_id on both sides, so they share a [user_id, nil] group and keep
  # the old same-user timing check — the labeled legacy duplicate incidents in
  # test/anomaly_expectations.yml still surface. Credit-purchase confirmations
  # carry no order either and are grouped the same way.
  #
  # Team members are skipped — admin self-tests are not member-facing
  # duplicate bugs, so neither the [RAPID DUPLICATE] tag nor the Email Health
  # counter should count them.
  #
  # A pair with an edit between the two sends is a quick edit, not a double
  # send (#424: a member added an item 15s after ordering and got two correct
  # confirmations).
  def each_rapid_pair(messages)
    messages.group_by { |m| [ m.user_id, m.order_id ] }.each do |(user_id, order_id), order_msgs|
      next if admin_user_ids.include?(user_id)

      order_msgs.sort_by { |m| m.sent_at || m.created_at }.each_cons(2) do |a, b|
        a_at = a.sent_at || a.created_at
        b_at = b.sent_at || b.created_at
        next unless (b_at - a_at).to_f.abs < CONFIRMATION_DUP_WINDOW
        next if edited_between?(order_id, a_at, b_at)

        yield(user_id, a, b)
      end
    end
  end

  # True when the order's items were rewritten after the first confirmation
  # went out. OrdersController#update always rewrites them, so this catches
  # every edit, and it's scoped to the order: an edit to another order, or by
  # another member, can't hide a real duplicate. Credit confirmations (no
  # order_id) can't be edits.
  def edited_between?(order_id, from, to)
    order_id.present? && OrderItem.where(order_id: order_id)
      .where("created_at > ? AND created_at < ?", from, to).exists?
  end

  def admin_user_ids
    @admin_user_ids ||= User.admin.pluck(:id).to_set
  end

  def rapid_confirmation_dup_ids(messages)
    set = Set.new
    each_rapid_pair(messages) do |_user_id, a, b|
      set << a.id
      set << b.id
    end
    set
  end

  # Explicit count for the Email Health section. A nonzero count is the real
  # duplicate-send bug (issue #331 class: the same order confirmed twice); an
  # explicit zero stops the analysis from speculating one out of order-edit
  # confirmations or separate orders placed minutes apart.
  def rapid_duplicate_summary_text
    pair_count = 0
    affected_users = Set.new
    feed_menus.each do |menu|
      messages_for(menu).where("mailer LIKE 'ConfirmationMailer%'").group_by(&:mailer).each_value do |messages|
        each_rapid_pair(messages) do |user_id, _a, _b|
          pair_count += 1
          affected_users << user_id
        end
      end
    end

    if pair_count.zero?
      "Rapid duplicate confirmations: 0 this week (same order confirmed twice within #{CONFIRMATION_DUP_WINDOW / 60} min; separate orders placed minutes apart are not duplicates)"
    else
      "Rapid duplicate confirmations: #{pair_count} pair#{'s' unless pair_count == 1} for the same order within #{CONFIRMATION_DUP_WINDOW / 60} min affecting #{affected_users.size} member#{'s' unless affected_users.size == 1} — real duplicate-send bug (see [RAPID DUPLICATE] events)"
    end
  end

  def partition_for_verbose(messages, by_user_and_day, rapid_dup_ids)
    if rapid_dup_ids
      dup_msgs = messages.select { |m| rapid_dup_ids.include?(m.id) }
      sample = (messages - dup_msgs).first(10)
      [ dup_msgs, sample ]
    else
      dup_msgs = by_user_and_day.select { |_, msgs| msgs.size > 1 }.values.flatten
      sample = by_user_and_day.select { |_, msgs| msgs.size == 1 }.values.flatten.first(10)
      [ dup_msgs, sample ]
    end
  end

  def email_events(verbose: false)
    events = []
    feed_menus.each do |menu|
      messages_by_mailer = messages_for(menu).includes(:user).group_by(&:mailer)

      messages_by_mailer.each do |mailer, messages|
        label = MAILER_LABELS[mailer] || mailer

        if verbose
          # Group messages for duplicate detection. Strategy differs by mailer:
          # - Reminder/menu mailers: group by [user_id, pickup_day_id] so legitimate
          #   multi-day reminders (Thu + Sat) are not flagged as duplicates.
          # - ConfirmationMailer#*: order edits intentionally fire a fresh confirmation,
          #   so multiple sends across the week are expected, not a bug. Only treat as
          #   a real duplicate if two sends for the same order land within
          #   CONFIRMATION_DUP_WINDOW of each other — that window is too tight
          #   for a user to have re-edited. Different orders never pair up.
          is_confirmation = mailer.start_with?("ConfirmationMailer")
          rapid_dup_ids = is_confirmation ? rapid_confirmation_dup_ids(messages) : nil

          if is_confirmation
            by_user_and_day = nil
          else
            by_user_and_day = messages.group_by { |m| [ m.user_id, m.pickup_day_id ] }
          end

          duplicates, sample = partition_for_verbose(messages, by_user_and_day, rapid_dup_ids)

          (duplicates + sample).sort_by { |m| m.sent_at || m.created_at }.each do |msg|
            user_name = msg.user&.name || "Unknown"
            parts = [ "sent #{msg.sent_at&.strftime('%-m/%d %l:%M%P')&.strip}" ]
            parts << "opened #{msg.opened_at.strftime('%-m/%d %l:%M%P').strip}" if msg.opened_at
            parts << "clicked #{msg.clicked_at.strftime('%-m/%d %l:%M%P').strip}" if msg.clicked_at

            dup_note =
              if is_confirmation
                rapid_dup_ids.include?(msg.id) ? " [RAPID DUPLICATE — same order confirmed twice within #{CONFIRMATION_DUP_WINDOW / 60} min]" : ""
              else
                dup_key = [ msg.user_id, msg.pickup_day_id ]
                by_user_and_day[dup_key].size > 1 ? " [DUPLICATE — #{by_user_and_day[dup_key].size}x]" : ""
              end

            events << Event.new(
              timestamp: msg.sent_at || msg.created_at,
              category: "email",
              action: "email_sent",
              description: "#{label} to #{user_name} (#{parts.join(', ')})#{dup_note}",
              details: { source: "ahoy_message", id: msg.id, mailer: mailer }
            )
          end

          if is_confirmation
            edited_users = messages.group_by(&:user_id).select { |_, msgs| msgs.size > 1 }
            if edited_users.any?
              events << Event.new(
                timestamp: messages.last.sent_at || messages.last.created_at,
                category: "email",
                action: "email_summary",
                description: "#{label}: #{edited_users.size} member(s) received >1 confirmation (order edits fire fresh confirmations — this is expected)",
                details: { source: "ahoy_messages", mailer: mailer, edited_user_count: edited_users.size }
              )
            end
          end

          omitted = messages.size - duplicates.size - sample.size
          if omitted > 0
            events << Event.new(
              timestamp: messages.last.sent_at || messages.last.created_at,
              category: "email",
              action: "email_sent",
              description: "#{label}: #{omitted} more normal sends omitted (see summary above)",
              details: { source: "ahoy_messages", mailer: mailer }
            )
          end
        else
          messages.group_by { |m| (m.sent_at || m.created_at).to_date }.each do |date, daily_msgs|
            sent_count = daily_msgs.size
            opened_count = daily_msgs.count { |m| m.opened_at.present? }
            open_rate = sent_count > 0 ? (opened_count.to_f / sent_count * 100).round : 0
            timestamp = daily_msgs.filter_map(&:sent_at).min || daily_msgs.map(&:created_at).min

            # Opens keep arriving for ~24h after a send; a snapshot taken hours
            # after the batch reads roughly half the eventual rate.
            last_sent = daily_msgs.filter_map(&:sent_at).max || daily_msgs.map(&:created_at).max
            maturing = last_sent > 24.hours.ago
            description = "#{opened_count}/#{sent_count} #{label.downcase} opened (#{open_rate}%)"
            if maturing
              hours_ago = ((Time.current - last_sent) / 1.hour).round
              description += " — sent #{hours_ago}h ago, open rate still maturing"
            end

            events << Event.new(
              timestamp: timestamp,
              category: "email",
              action: "email_summary",
              description: description,
              details: { source: "ahoy_messages", mailer: mailer, sent: sent_count, opened: opened_count, open_rate: open_rate, date: date.to_s, maturing: maturing }
            )
          end
        end
      end
    end
    events
  end
end
