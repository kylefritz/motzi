ActiveAdmin.register_page "Activity Feed" do
  menu parent: "Advanced", label: "Activity", priority: 0

  # Preview the full prompt that would be sent to Claude
  page_action :prompt_preview, method: :get do
    week_id = params[:week_id] || Time.zone.now.week_id
    detector = AnomalyDetector.new(week_id)

    text = "=== SYSTEM PROMPT ===\n\n#{detector.system_prompt}\n\n=== USER MESSAGE ===\n\n#{detector.build_user_message}"
    render plain: text, content_type: "text/plain"
  end

  page_action :set_model, method: :post do
    model = params[:model]
    if AnomalyDetector::MODEL_PRICING.key?(model)
      Setting.anomaly_model = model
      redirect_to admin_activity_feed_path(week_id: params[:week_id]),
        notice: "Anomaly model changed to #{AnomalyDetector::MODEL_PRICING[model][:label]}."
    else
      redirect_to admin_activity_feed_path(week_id: params[:week_id]),
        alert: "Unknown model: #{model}"
    end
  end

  # Quick operator reply on an analysis — stored like an email reply and fed
  # into the next analysis prompt, closing the feedback loop without email.
  page_action :reply, method: :post do
    analysis = AnomalyAnalysis.find(params[:analysis_id])
    body = params[:body].to_s.strip

    if body.blank?
      redirect_to admin_activity_feed_path(week_id: analysis.week_id), alert: "Reply can't be blank."
    else
      analysis.replies.create!(
        user: current_admin_user,
        author_email: current_admin_user.email,
        author_name: current_admin_user.name,
        body: body,
        source: :admin
      )
      redirect_to admin_activity_feed_path(week_id: analysis.week_id),
        notice: "Reply saved — it will be included in the next analysis prompt."
    end
  end

  # Analyze with Claude (enqueues background job)
  page_action :analyze, method: :post do
    week_id = params[:week_id] || Time.zone.now.week_id
    AnalyzeAnomaliesJob.perform_later(week_id: week_id, trigger: "manual", user_id: current_admin_user.id)
    redirect_to admin_activity_feed_path(week_id: week_id),
      notice: "Analysis queued — results will appear below when ready."
  end

  content title: "Activity Feed" do
    week_id = params[:week_id] || Time.zone.now.week_id
    feed = ActivityFeed.new(week_id)
    events = feed.summary
    email_summary = feed.email_summary
    analyses = AnomalyAnalysis.for_week(week_id).includes(:replies).order(created_at: :desc)
    headline_metrics = feed.headline_metrics
    commits = feed.git_commits
    comparison = feed.comparison_snapshot

    week_start = Time.zone.from_week_id(week_id)
    week_end = week_start + 6.days
    weeks = (0..16).map { |i| (Time.zone.now - i.weeks).week_id }.uniq

    # Week header
    menu = feed.primary_menu
    div class: "activity-feed-header" do
      span(menu&.name || week_id, class: "week-id")
      span "#{week_id} · #{week_start.strftime('%A %-m/%-d')} — #{week_end.strftime('%A %-m/%-d/%Y')}", class: "date-range"
    end

    # Week navigation + controls on same line
    div class: "activity-toolbar" do
      div class: "activity-feed-nav" do
        weeks.each do |wid|
          if wid == week_id
            span wid
          else
            a wid, href: admin_activity_feed_path(week_id: wid)
          end
        end
      end

      div class: "activity-controls" do
        div class: "export-links" do
          a "Prompt Preview", href: admin_activity_feed_prompt_preview_path(week_id: week_id), target: "_blank"
        end

        current_model = AnomalyDetector.model
        div class: "model-pills" do
          AnomalyDetector::MODEL_PRICING.each do |model_id, info|
            pricing = "$#{info[:input]}/$#{info[:output]} per 1M tokens"
            if model_id == current_model
              span info[:label], class: "model-pill active", title: pricing
            else
              a info[:label], href: admin_activity_feed_set_model_path(model: model_id, week_id: week_id), class: "model-pill", title: pricing, "data-method": :post
            end
          end
        end

        analyze_tooltip = "Sends this week's activity feed to Claude (#{AnomalyDetector.model_label}). Results are emailed to the bakery operator."
        div class: "analyze-area" do
          text_node button_to(
            "Analyze with Claude",
            admin_activity_feed_analyze_path(week_id: week_id),
            method: :post,
            title: analyze_tooltip
          )
        end
      end
    end

    div id: "analysis-status", "data-week-id": week_id, class: "analysis-progress" do
      span id: "analysis-loader", class: "spinner"
      span id: "analysis-timer", class: "elapsed"
      span id: "analysis-message", class: "progress-msg"
    end

    # Weekly trends chart
    trend_data = weeks.map do |wid|
      ws = Time.zone.from_week_id(wid)
      we = ws + 7.days
      # By pickup week, so a menu filed under the wrong week_id still lands in its own week.
      menus = Menu.for_pickup_week(wid)
      order_count = menus.any? ? Order.where(menu_id: menus.select(:id)).count : 0
      item_count = menus.any? ? OrderItem.joins(:order).where(orders: { menu_id: menus.select(:id) }).count : 0
      email_count = menus.any? ? Ahoy::Message.where(menu_id: menus.select(:id)).count : 0
      visitor_count = Ahoy::Visit.where(started_at: ws..we).distinct.count(:visitor_token)
      uptime_counts = UptimeCheck.for_period(ws..we).group(:up).count
      uptime_total = uptime_counts.values.sum
      uptime_pct = uptime_total.positive? ? ((uptime_counts[true] || 0) * 100.0 / uptime_total).round(2) : nil
      { week: wid, orders: order_count, items: item_count, emails: email_count, visitors: visitor_count, uptime: uptime_pct }
    end

    panel "Weekly Trends" do
      div style: "position: relative; width: 100%; height: 180px; min-width: 0; overflow: hidden;" do
        canvas id: "weekly-trends-chart"
      end
      script src: "https://cdn.jsdelivr.net/npm/chart.js@4/dist/chart.umd.min.js"
      script do
        text_node <<~JS.html_safe
          document.addEventListener('DOMContentLoaded', function() {
            var selectedWeek = #{week_id.to_json};
            var currentWeek = #{Time.zone.now.week_id.to_json};
            var chartConfig = {
              type: 'line',
              data: {
                labels: #{trend_data.map { |d| d[:week] }.to_json},
                datasets: [
                  {
                    label: 'Orders',
                    data: #{trend_data.map { |d| d[:orders] }.to_json},
                    borderColor: '#2E7D32',
                    backgroundColor: 'rgba(46, 125, 50, 0.1)',
                    borderWidth: 2,
                    tension: 0.3,
                    fill: true,
                    yAxisID: 'y_orders',
                    pointRadius: 3
                  },
                  {
                    label: 'Items',
                    data: #{trend_data.map { |d| d[:items] }.to_json},
                    borderColor: '#66BB6A',
                    backgroundColor: 'rgba(102, 187, 106, 0.05)',
                    borderWidth: 2,
                    borderDash: [4, 3],
                    tension: 0.3,
                    fill: false,
                    yAxisID: 'y_orders',
                    pointRadius: 3
                  },
                  {
                    label: 'Emails Sent',
                    data: #{trend_data.map { |d| d[:emails] }.to_json},
                    borderColor: '#D5482C',
                    backgroundColor: 'rgba(213, 72, 44, 0.1)',
                    borderWidth: 2,
                    tension: 0.3,
                    fill: true,
                    yAxisID: 'y_emails',
                    pointRadius: 3
                  },
                  {
                    label: 'Visitors',
                    data: #{trend_data.map { |d| d[:visitors] }.to_json},
                    borderColor: '#888888',
                    backgroundColor: 'rgba(136, 136, 136, 0.1)',
                    borderWidth: 2,
                    tension: 0.3,
                    fill: true,
                    yAxisID: 'y_emails',
                    pointRadius: 3
                  },
                  {
                    label: 'Uptime %',
                    data: #{trend_data.map { |d| d[:uptime] }.to_json},
                    borderColor: '#352C63',
                    borderWidth: 2,
                    borderDash: [2, 2],
                    tension: 0,
                    fill: false,
                    spanGaps: false,
                    yAxisID: 'y_uptime',
                    pointRadius: 3
                  }
                ]
              },
              options: {
                responsive: true,
                maintainAspectRatio: false,
                interaction: { intersect: false, mode: 'index' },
                plugins: {
                  legend: { display: false }
                },
                scales: {
                  y_orders: { beginAtZero: true, position: 'left', grid: { color: 'rgba(0,0,0,0.05)' }, title: { display: true, text: 'Orders', color: '#2E7D32' } },
                  y_emails: { beginAtZero: true, position: 'right', grid: { drawOnChartArea: false }, title: { display: true, text: 'Emails / Visitors', color: '#888' } },
                  // 90–100 window: on a 0–100 axis a dip to 99% would be invisible
                  y_uptime: { min: 90, max: 100.5, display: false },
                  x: {
                    type: 'category',
                    grid: { display: false },
                    ticks: {
                      padding: 8,
                      font: function(context) {
                        var label = context.chart.data.labels[context.index];
                        if (label === currentWeek) return { weight: 'bold' };
                        return {};
                      },
                      color: function(context) {
                        var label = context.chart.data.labels[context.index];
                        return label === selectedWeek ? '#352C63' : '#666';
                      }
                    }
                  }
                },
                layout: { padding: { right: 16 } }
              }
            };

            chartConfig.plugins = [{
              afterDraw: function(chart) {
                var xAxis = chart.scales.x;
                var ctx = chart.ctx;
                var labels = chart.data.labels;
                labels.forEach(function(label, i) {
                  if (label === selectedWeek) {
                    var x = xAxis.getPixelForTick(i);
                    var y = xAxis.bottom - 2;
                    ctx.save();
                    ctx.strokeStyle = '#352C63';
                    ctx.lineWidth = 3;
                    ctx.beginPath();
                    ctx.moveTo(x - 20, y);
                    ctx.lineTo(x + 20, y);
                    ctx.stroke();
                    ctx.restore();
                  }
                });
              }
            }];
            var weekUrls = #{weeks.map { |wid| [ wid, admin_activity_feed_path(week_id: wid) ] }.to_h.to_json};
            var chart = new Chart(document.getElementById('weekly-trends-chart'), chartConfig);
            chart.canvas.addEventListener('click', function(e) {
              var xAxis = chart.scales.x;
              if (e.offsetY >= xAxis.top) {
                var labels = chart.data.labels;
                for (var i = 0; i < labels.length; i++) {
                  var x = xAxis.getPixelForTick(i);
                  if (Math.abs(e.offsetX - x) < 30) {
                    window.location.href = weekUrls[labels[i]];
                    break;
                  }
                }
              }
            });
            chart.canvas.addEventListener('mousemove', function(e) {
              var xAxis = chart.scales.x;
              if (e.offsetY >= xAxis.top) {
                var labels = chart.data.labels;
                for (var i = 0; i < labels.length; i++) {
                  var x = xAxis.getPixelForTick(i);
                  if (Math.abs(e.offsetX - x) < 30) {
                    chart.canvas.style.cursor = 'pointer';
                    return;
                  }
                }
              }
              chart.canvas.style.cursor = 'default';
            });
          });
        JS
      end
    end

    # Activity panel (email health + daily grid)
    grid = feed.daily_grid
    grid_columns = feed.grid_columns

    div class: "daily-stats-row" do
    panel "Daily Stats" do
      if grid_columns.empty?
        para "No activity for #{week_id}", style: "color: #999"
      else
        div style: "overflow-x: auto" do
          table class: "activity-grid" do
            thead do
              tr do
                th "Day"
                grid_columns.each do |col|
                  th(ActivityFeed::GRID_COLUMN_LABELS[col] || col.humanize)
                end
              end
            end
            tbody do
              grid.each do |date, actions|
                is_today = date == Time.zone.today
                tr class: is_today ? "is-today" : nil do
                  td do
                    text_node date.strftime("%a %-m/%-d")
                    span "today", class: "today-label" if is_today
                  end
                  grid_columns.each do |col|
                    td do
                      evts_for_cell = actions[col] || []
                      if evts_for_cell.any?
                        evts_for_cell.each do |e|
                          div class: "cell-item" do
                            case e.action
                            when "daily_visits"
                              next_day = (Date.parse(e.details[:date]) + 1).to_s
                              a href: admin_visits_path(q: { started_at_gteq: e.details[:date], started_at_lteq: next_day }), class: "cell-link" do
                                span e.details[:unique].to_s, class: "cell-num"
                                span " visitors ", class: "cell-label"
                                span "(#{e.details[:visits]} hits)", class: "cell-dim"
                              end
                            when "orders_summary"
                              d = e.details
                              next_day = (Date.parse(d[:date]) + 1).to_s
                              a href: admin_orders_path(q: { created_at_gteq: d[:date], created_at_lteq: next_day }), class: "cell-link" do
                                span d[:count].to_s, class: "cell-num"
                                span d[:preorder] ? " holiday pre-orders " : " orders ", class: "cell-label"
                                span "(#{d[:item_count]} items)", class: "cell-dim" if d[:item_count].to_i > 0
                              end
                            when "credits_summary"
                              d = e.details
                              next_day = (Date.parse(d[:date]) + 1).to_s
                              a href: admin_credit_items_path(q: { created_at_gteq: d[:date], created_at_lteq: next_day }), class: "cell-link" do
                                span d[:count].to_s, class: "cell-num"
                                span " purchases ", class: "cell-label"
                                span "$#{'%.0f' % d[:total_credits].to_f}", class: "cell-dim"
                              end
                            when "email_summary"
                              d = e.details
                              rate_color = d[:open_rate] >= 50 ? "green" : d[:open_rate] >= 20 ? "orange" : "red"
                              label = ActivityFeed::MAILER_LABELS[d[:mailer]]&.downcase&.gsub(/ (email|confirmations|reminders)/, "") || d[:mailer]
                              next_day = (Date.parse(d[:date]) + 1).to_s
                              a href: admin_emails_path(q: { sent_at_gteq: d[:date], sent_at_lteq: next_day }), class: "cell-link" do
                                span d[:sent].to_s, class: "cell-num"
                                span " #{label}", class: "cell-label"
                                span " · #{d[:open_rate]}% opened", style: "color: #{rate_color}", class: "cell-dim", title: "Tracking pixel open-rate percent"
                              end
                            when "uptime_summary"
                              d = e.details
                              color = d[:failures].to_i.zero? ? "green" : "red"
                              next_day = (Date.parse(d[:date]) + 1).to_s
                              a href: admin_uptime_checks_path(q: { checked_at_gteq: d[:date], checked_at_lteq: next_day }), class: "cell-link" do
                                span "#{d[:pct]}%", class: "cell-num", style: "color: #{color}"
                                span " up ", class: "cell-label"
                                span "(#{d[:checks]} checks)", class: "cell-dim"
                              end
                            when "recurring_jobs_summary"
                              span e.description, class: "cell-label"
                            else
                              text_node e.description
                            end
                          end
                        end
                      else
                        span "—", class: "cell-empty"
                      end
                    end
                  end
                end
              end
            end
            tfoot do
              tr class: "totals-row" do
                td do
                  strong "Total"
                end
                grid_columns.each do |col|
                  td do
                    all_events = grid.values.flat_map { |actions| actions[col] || [] }
                    case col
                    when "daily_visits"
                      total_unique = all_events.sum { |e| e.details[:unique].to_i }
                      total_visits = all_events.sum { |e| e.details[:visits].to_i }
                      span total_unique.to_s, class: "cell-num"
                      span " visitors ", class: "cell-label"
                      span "(#{total_visits} hits)", class: "cell-dim"
                    when "orders_summary"
                      total = all_events.sum { |e| e.details[:count].to_i }
                      total_items = all_events.sum { |e| e.details[:item_count].to_i }
                      span total.to_s, class: "cell-num"
                      span " orders ", class: "cell-label"
                      span "(#{total_items} items)", class: "cell-dim" if total_items > 0
                    when "credits_summary"
                      total_count = all_events.sum { |e| e.details[:count].to_i }
                      total_credits = all_events.sum { |e| e.details[:total_credits].to_f }
                      span total_count.to_s, class: "cell-num"
                      span " purchases ", class: "cell-label"
                      span "$#{'%.0f' % total_credits}", class: "cell-dim"
                    when "email_summary"
                      total_sent = all_events.sum { |e| e.details[:sent].to_i }
                      total_opened = all_events.sum { |e| e.details[:opened].to_i }
                      rate = total_sent > 0 ? (total_opened.to_f / total_sent * 100).round : 0
                      span total_sent.to_s, class: "cell-num"
                      rate_color = rate >= 50 ? "green" : rate >= 20 ? "orange" : "red"
                      span " · #{rate}% opened", style: "color: #{rate_color}", class: "cell-dim"
                    when "recurring_jobs_summary"
                      total_runs = all_events.sum { |e| e.details[:total].to_i }
                      incomplete = all_events.sum { |e| e.details[:total].to_i - e.details[:finished].to_i }
                      span total_runs.to_s, class: "cell-num"
                      span " runs", class: "cell-label"
                      span " (#{incomplete} incomplete)", class: "cell-dim" if incomplete.positive?
                    when "uptime_summary"
                      total_checks = all_events.sum { |e| e.details[:checks].to_i }
                      total_failures = all_events.sum { |e| e.details[:failures].to_i }
                      pct = total_checks > 0 ? ((total_checks - total_failures).to_f / total_checks * 100).round : 0
                      span "#{pct}%", class: "cell-num", style: "color: #{total_failures.zero? ? 'green' : 'red'}"
                      span " up ", class: "cell-label"
                      span "(#{total_checks} checks)", class: "cell-dim"
                    else
                      span "—", class: "cell-empty"
                    end
                  end
                end
              end
            end
          end
        end
      end
    end

    div class: "dense-section section-commits" do
      div class: "dense-section-header" do
        span "Code Changes", class: "dense-title"
        span "master", class: "dense-meta"
      end
      if commits.any?
        div class: "commit-list" do
          commits.reverse_each do |commit|
            div class: "commit-card #{'is-current-week' if commit.current_week}" do
              div class: "commit-meta" do
                span commit.committed_at.strftime("%a %-m/%-d %l:%M%P").strip, class: "commit-time"
                if commit.current_week
                  span "this week", class: "commit-badge"
                end
              end
              div class: "commit-title" do
                text_node commit.summary
              end
              div class: "commit-links" do
                if commit.url.present?
                  a commit.short_sha, href: commit.url, target: "_blank", rel: "noopener"
                else
                  span commit.short_sha
                end
              end
            end
          end
        end
      else
        para "No commit history available for this window.", class: "empty-state"
      end
    end
    end # daily-stats-row

    panel "At a Glance" do
      label_order = ActivityFeed::MAILER_LABELS.keys
      sorted_stats = email_summary.sort_by { |k, _| label_order.index(k) || label_order.size }.map(&:last)
      div class: "glance-row" do
        headline_metrics.each do |metric|
          div class: "glance-stat tone-#{metric[:tone]}" do
            div metric[:label], class: "glance-label"
            div metric[:value].to_s, class: "glance-num"
            div metric[:detail], class: "glance-detail" if metric[:detail].present?
            if metric[:delta].present?
              delta_attrs = { class: "glance-delta tone-#{metric[:tone]}-text" }
              delta_attrs[:title] = metric[:delta_tooltip] if metric[:delta_tooltip].present?
              div metric[:delta], **delta_attrs
            end
          end
        end
        # Claude analysis cost for this week
        week_cost_cents = analyses.sum(:cost_cents)
        if week_cost_cents > 0
          div class: "glance-stat" do
            div "Claude Cost", class: "glance-label"
            div "$#{'%.2f' % (week_cost_cents / 100.0)}", class: "glance-num"
            models_used = analyses.pluck(:model_used).uniq.map { |m| AnomalyDetector.label_for(m) }.join(", ")
            div "#{analyses.size} report#{'s' if analyses.size != 1} · #{models_used}", class: "glance-detail"
          end
        end

        sorted_stats.each do |row|
          div class: "glance-stat" do
            div row[:label], class: "glance-label"
            if row[:sent] > 0
              div "#{row[:sent]} sent", class: "glance-num"
              rate = row[:open_rate]
              rate_color = rate >= 50 ? "green" : rate >= 20 ? "orange" : "red"
              div class: "glance-detail" do
                span "#{rate}% opened", style: "color: #{rate_color}", title: "Tracking pixel open-rate percent"
                if row[:clicked] > 0
                  span " · #{row[:clicked]} clicked"
                end
              end
            else
              div "—", class: "glance-detail"
            end
          end
        end
      end
    end

    # Email panel removed — merged into "At a Glance" above

    # App Memory: Heroku log metrics per dyno, plus in-process samples (any host)
    memory_summary = DynoMetric.summary_for_period(week_start, week_start + 7.days)
    panel "App Memory" do
      if memory_summary.any?
        div style: "overflow-x: auto" do
          table_for memory_summary.sort_by { |d, _| d }.map { |series, stats| stats.merge(series: series) } do
            column("Process") { |s| s[:series] }
            column("Avg") { |s| "#{s[:avg_memory_total]}MB" }
            column("Max") { |s| "#{s[:max_memory_total]}MB" }
            # Heroku's quota, or the in-process warning line (MEMORY_WARN_MB).
            column("Limit") { |s|
              limit = s[:memory_quota] || s[:memory_threshold]
              limit ? "#{limit}MB" : "—"
            }
            column("Usage") { |s|
              limit = s[:memory_quota] || s[:memory_threshold]
              next "—" unless limit&.positive?
              pct = (s[:max_memory_total].to_f / limit * 100).round
              color = pct >= 90 ? "red" : pct >= 70 ? "orange" : "green"
              span "#{pct}%", style: "color: #{color}; font-weight: bold"
            }
            column("Swap") { |s| s[:max_memory_swap] ? "#{s[:max_memory_swap]}MB" : "—" }
            column("R14") { |s|
              next "—" if s[:source] == DynoMetric::PROCESS
              if s[:total_r14] > 0
                span s[:total_r14], style: "color: red; font-weight: bold"
              else
                "0"
              end
            }
            column("High episodes") { |s|
              next "—" unless s[:source] == DynoMetric::PROCESS
              episodes = s[:high_memory_episodes]
              episodes.positive? ? span(episodes, style: "color: red; font-weight: bold") : "0"
            }
            column("Restarts") { |s| s[:source] == DynoMetric::PROCESS ? s[:restarts] : "—" }
            column("Samples") { |s| s[:sample_count] }
          end
        end
        if memory_summary.values.any? { |s| s[:errors].any? }
          div class: "dyno-errors" do
            h4 "Application Errors"
            ul do
              memory_summary.values.flat_map { |s| s[:errors] }.uniq.first(10).each do |err|
                li err, style: "font-family: monospace; font-size: 11px; word-break: break-all;"
              end
            end
          end
        end
      else
        para "No memory data yet. Data will appear after SampleProcessMemoryJob runs.", class: "empty-state"
      end
    end

    # Admin events
    admin_events = events.select { |e| e.category == "admin" }
    if admin_events.any?
      panel "Admin Events (#{admin_events.size})" do
        table_for admin_events do
          column("Time") { |e| e.timestamp&.strftime("%y-%m-%d %l:%M%P") }
          column("Action") { |e| e.action.to_s.humanize }
          column("Description") { |e| e.description }
        end
      end
    end

    # Claude Analyses
    if analyses.any?
      # escape_html: the report is model output built from member-written text, so
      # raw tags in it must not reach the admin's browser (same reason as Order#comments_html).
      markdown = Redcarpet::Markdown.new(Redcarpet::Render::HTML.new(escape_html: true), tables: true, fenced_code_blocks: true, autolink: true)
      panel "Claude Analyses" do
        analyses.each do |analysis|
          div class: "analysis-card" do
            div class: "analysis-header" do
              span analysis.created_at.strftime("%-m/%-d %l:%M%P").strip, class: "analysis-time"
              span "(#{analysis.trigger})", class: "analysis-meta"
              if analysis.user
                span "by #{analysis.user.name}", class: "analysis-meta"
              end
            end

            div class: "analysis-body" do
              text_node markdown.render(analysis.result).html_safe
            end

            if analysis.replies.any?
              div class: "analysis-replies", style: "margin-top: 16px; padding-top: 12px; border-top: 1px solid #eee" do
                h4 "Replies (#{analysis.replies.size})", style: "margin: 0 0 8px; font-size: 13px; color: #666"
                analysis.replies.each do |reply|
                  div class: "analysis-reply", style: "margin-bottom: 10px; padding: 8px 12px; background: #f9f9fb; border-left: 3px solid #352C63; font-size: 13px" do
                    div style: "font-weight: 500; color: #352C63; margin-bottom: 4px" do
                      who = reply.author_name.presence || reply.author_email
                      text_node "#{who} · #{reply.created_at.strftime('%-m/%-d %l:%M%P').strip} · via #{reply.source}"
                    end
                    div style: "white-space: pre-wrap; color: #2E2927" do
                      text_node reply.body
                    end
                  end
                end
              end
            end

            div class: "analysis-reply-form", style: "margin-top: 12px" do
              form action: admin_activity_feed_reply_path, method: :post do
                input type: "hidden", name: "authenticity_token", value: form_authenticity_token
                input type: "hidden", name: "analysis_id", value: analysis.id
                textarea name: "body", rows: 2,
                  placeholder: "Acknowledge or correct a finding — your reply is fed into the next analysis",
                  style: "width: 100%; box-sizing: border-box; font-size: 13px; padding: 6px 8px"
                button "Reply", type: "submit", style: "margin-top: 4px"
              end
            end

            div class: "analysis-footer" do
              cost = analysis.cost || AnomalyDetector.estimate_cost(analysis.input_tokens, analysis.output_tokens, analysis.model_used)
              span do
                span "Model", class: "meta-label"
                text_node(analysis.api_model || analysis.model_used)
              end
              span do
                span "Tokens", class: "meta-label"
                text_node "#{analysis.input_tokens.to_i.to_fs(:delimited)} in / #{analysis.output_tokens.to_i.to_fs(:delimited)} out"
              end
              if analysis.cache_creation_input_tokens.to_i > 0 || analysis.cache_read_input_tokens.to_i > 0
                span do
                  span "Cache", class: "meta-label"
                  parts = []
                  parts << "#{analysis.cache_creation_input_tokens.to_i.to_fs(:delimited)} write" if analysis.cache_creation_input_tokens.to_i > 0
                  parts << "#{analysis.cache_read_input_tokens.to_i.to_fs(:delimited)} read" if analysis.cache_read_input_tokens.to_i > 0
                  text_node parts.join(" / ")
                end
              end
              if analysis.stop_reason.present?
                span do
                  span "Stop", class: "meta-label"
                  text_node analysis.stop_reason
                end
              end
              span do
                span "Cost", class: "meta-label"
                text_node "$#{'%.4f' % cost}"
              end
            end
          end
        end
      end
    end
  end
end
