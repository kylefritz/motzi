include PriceHelper
ActiveAdmin.register_page "Dashboard" do
  menu priority: 1

  page_action :enqueue_queue_demo, method: :post do
    QueueDemoJob.perform_later(current_admin_user.id)
    redirect_to admin_dashboard_path, notice: "Queued demo job on the demo queue. Watch progress in Jobs."
  end

  page_action :send_test_emails, method: :post do
    EmailTestJob.perform_later
    redirect_to admin_dashboard_path, notice: "Test emails queued for #{User.kyle&.email}. Check letter_opener."
  end

  # Marketing-site preview: only ever touches the signed-in admin's own flag.
  page_action :start_marketing_preview, method: :post do
    current_admin_user.update!(preview_marketing: true)
    redirect_to "/"
  end

  page_action :stop_marketing_preview, method: :post do
    current_admin_user.update!(preview_marketing: false)
    redirect_to admin_dashboard_path, notice: "Stopped previewing the new site."
  end

  content title: "Hello friend" do
    if Rails.env.development?
      div class: "flash flash_alert ap-devnote" do
        text_node "Local dev — emails open in browser via "
        a "letter_opener", href: "/letter_opener"
        text_node "."
      end
    end

    menu = Menu.current
    holiday_menu = Menu.current_holiday
    # The same week's pizza nights are Ezra's: their own section under the bread
    pizza_menu = Menu.preorder_for_week(menu.pickup_week_id || menu.week_id)
    bake_menus = [ menu, holiday_menu ].compact

    # as_of: look at the charts as they stood at another moment (development
    # and tests only), e.g. ?as_of=2026-10-13T10:00 for a Tuesday mid-week.
    as_of = (Time.zone.parse(params[:as_of].to_s) unless Rails.env.production?)
    insights = DashboardInsights.new(menu: menu, holiday_menu: holiday_menu, now: as_of || Time.zone.now)
    special_requests = menu.orders.includes(:user).with_comments.to_a
    low_credit_users = SqlQuery.new(:low_credit_users, balance: 4, ordered_within_days: 30).execute

    # What the page is opened for on a phone: find a member, open a pickup
    # list, peek at the menu.
    today = (as_of || Time.zone.now).to_date
    render "admin/dashboard/quick_bar", menu: menu, today: today,
           pickup_days: quick_bar_pickup_days(bake_menus + [ pizza_menu ], today: today)

    # What needs a look right now. Each tile jumps to the panel behind it.
    panel "This week", id: "this-week" do
      div class: "dash-tiles" do
        insights.tiles(special_requests: special_requests.size, low_credit: low_credit_users.size).each do |tile|
          attrs = { class: "glance-stat dash-tile tone-#{tile[:tone]}", id: "tile-#{tile[:key]}" }
          attrs[:href] = tile[:href] if tile[:href]
          send(tile[:href] ? :a : :div, **attrs) do
            div tile[:label], class: "glance-label"
            div tile[:value].to_s, class: "glance-num"
            div tile[:detail], class: "glance-detail" if tile[:detail].present?
            div tile[:delta], class: "glance-delta tone-#{tile[:tone]}-text" if tile[:delta].present?
          end
        end
      end
    end

    nearly_sold_out = insights.nearly_sold_out
    if nearly_sold_out.any?
      panel "Sold out or close", id: "limits" do
        para "These have a limit and are at 75% of it or more. Raise the limit on the menu if you can bake more.", class: "dash-note"
        table_for nearly_sold_out, class: "limits" do
          column("Item") { |r| r[:item_name] }
          column("Pickup") { |r| r[:day] }
          column("Ordered") { |r| "#{r[:ordered]} of #{r[:limit]}" }
          column("Left") { |r| r[:left].zero? ? "Sold out" : r[:left] }
        end
      end
    end

    special_requests_panel = proc do
      panel "Special Requests", id: "special-requests" do
        table_for special_requests do
          column ("comments") { |order| order.comments_html }
          column ("user") { |order| order.user }
          column ("order") { |order| order }
        end
      end
    end
    # The kitchen needs to see comments, so with any this week the panel sits
    # up here; with none it folds away under "Members".
    special_requests_panel.call if special_requests.any?

    # What to bake comes first in the page (and on a phone); the narrow
    # Menu / Orders / Sales column sits to its right on a desktop.
    columns do
      column span: 3 do
        panel "What to bake", id: "what-to-bake", "data-whats-new": "what-to-bake" do
          render "admin/menus/what_to_bake", { menus: bake_menus }
        end
        pizza_preps = pizza_menu ? PizzaKitchen.prep_for_days(pizza_menu.pickup_days) : []
        if pizza_preps.any?
          panel "What to make: Pizza", id: "what-to-make-pizza", class: "what-to-make-pizza-panel" do
            render "admin/menus/what_to_make_pizza", { preps: pizza_preps }
          end
        end
      end
      column do
        panel "Menu" do
          h4 a(menu.name, href: admin_menu_path(menu.id), class: "bigger")
          if holiday_menu
            h4 do
              a(holiday_menu.name, href: admin_menu_path(holiday_menu.id), class: "bigger")
              status_tag "Holiday", color: "orange", class: "holiday-tag"
            end
          end
        end

        panel "Orders" do
          def compute(name, subs)
            total = subs.count
            orders = Order.for_current_menu.where(user_id: subs.pluck(:id))
            {
              type: name,
              ordered: orders.count,
              not_ordered: total - orders.count,
              total: total,
              credits: orders.includes(order_items: :item).sum(&:credits)
            }
          end

          subscribers = compute("Subscribers", User.receive_weekly_menu)
          mp_orders = Order.for_current_menu.marketplace.includes(order_items: :item)
          marketplace = {
            type: "Marketplace",
            ordered: mp_orders.count,
            total: mp_orders.count,
            credits: mp_orders.sum(&:credits)
          }
          rows = [ subscribers, marketplace ]
          if holiday_menu
            h_orders = Order.for_holiday_menu.includes(order_items: :item)
            rows << { type: "Holiday", not_ordered: "—", ordered: h_orders.count, total: h_orders.count, credits: h_orders.sum(&:credits) }
          end
          table_for rows, class: "subscribers" do
            column("") { |h| h[:type] }
            column("Not yet") { |h| h[:not_ordered] }
            column("Orders") { |h| h[:ordered] }
            column("Credits") { |h| h[:credits] }
            column("Total") { |h| strong(h[:total]) }
          end
        end

        panel "Sales" do
          render "admin/menus/sales", { menu: menu }
          if holiday_menu
            h4 do
              text_node holiday_menu.name
              status_tag "Holiday", color: "orange", class: "holiday-tag"
            end
            render "admin/menus/sales", { menu: holiday_menu }
          end
        end
      end
    end

    # ── Everything below is folded shut on a phone and opened on a desktop
    #    (details.ap-fold[data-ap-open=wide], admin_pages.ts). ──

    # Charts: data comes from DashboardInsights; the drawing is in
    # app/views/admin/dashboard/_charts.html.erb.
    pace = insights.pace
    compared_to = "the last #{pace[:history_weeks]} menus"
    holiday_pace = insights.holiday_pace
    traffic = DashboardTraffic.new(now: as_of || Time.zone.now)

    details class: "ap-fold", id: "fold-trends", "data-ap-open": "wide" do
      summary "Trends"
      div class: "dash-row dash-row-wide-narrow" do
        panel "Order pace", id: "order-pace" do
          if pace[:usual].any?
            para class: "dash-note" do
              text_node "Orders in so far, against #{compared_to} at the same point in the week. "
              text_node "The band is the middle half of those weeks."
            end
          else
            para "Orders in so far. The usual pace shows up here once a few menus have gone out.", class: "dash-note"
          end
          div(class: "dash-chart") { canvas id: "chart-order-pace" }
        end

        panel "Items by pickup day", id: "pickup-days" do
          load = insights.pickup_day_load
          if load.any?
            para "Ordered so far, next to where that day usually ends up.", class: "dash-note"
            div(class: "dash-chart") { canvas id: "chart-pickup-days" }
          else
            para "No pickup days on this menu yet.", class: "empty-state"
          end
        end
      end

      div class: "dash-row dash-row-thirds" do
        panel "Orders by week", id: "weekly-orders" do
          if insights.weekly_orders.size > 1
            para "Each regular menu, by its first pickup day. Bars are orders; the line is items.", class: "dash-note"
            div(class: "dash-chart") { canvas id: "chart-weekly-orders" }
          else
            para "The trend shows up here after a couple of menus.", class: "empty-state"
          end
        end

        panel "Credits bought and used", id: "credits" do
          owed = insights.credit_liability
          para class: "dash-note" do
            text_node "#{number_with_delimiter(owed[:outstanding])} prepaid credits are still out with #{number_with_delimiter(owed[:holders])} #{'member'.pluralize(owed[:holders])}"
            if owed[:dormant].positive?
              text_node "; #{number_with_delimiter(owed[:dormant])} of them belong to people who haven't ordered in a year"
            end
            text_node "."
          end
          div(class: "dash-chart") { canvas id: "chart-credits" }
        end

        if holiday_pace
          panel "#{holiday_menu.name} pre-orders", id: "holiday-pace" do
            para class: "dash-note" do
              text_node "#{holiday_pace[:orders]} #{'pre-order'.pluralize(holiday_pace[:orders])}, #{holiday_pace[:items]} #{'item'.pluralize(holiday_pace[:items])}. "
              if holiday_pace[:deadline_at]
                closes = holiday_pace[:deadline_at].in_time_zone.strftime("%a %-m/%-d at %-l:%M%P").sub(":00", "")
                text_node holiday_pace[:days_left] ? "Ordering closes #{closes}." : "Ordering closed #{closes}."
              end
            end
            div(class: "dash-chart") { canvas id: "chart-holiday-pace" }
          end
        end
      end

      panel "Website traffic", id: "traffic", "data-whats-new": "website-traffic" do
        para class: "dash-note" do
          text_node "Visits where the page actually loaded in a browser, so scanners and most bots are left out, "
          text_node "and so are staff and test accounts and the uptime check. A visitor is one browser; "
          text_node "a visit ends after 4 hours without activity."
        end
        div class: "dash-tiles traffic-tiles" do
          traffic.tiles.each do |tile|
            div class: "glance-stat dash-tile tone-#{tile[:tone]}", id: "tile-#{tile[:key]}" do
              div tile[:label], class: "glance-label"
              div tile[:value].to_s, class: "glance-num"
              div tile[:detail], class: "glance-detail" if tile[:detail].present?
              div tile[:delta], class: "glance-delta tone-#{tile[:tone]}-text" if tile[:delta].present?
            end
          end
        end

        if traffic.any_visits?
          h4 "Visitors per day, last #{DashboardTraffic::WINDOW_DAYS} days", class: "traffic-heading"
          div(class: "dash-chart traffic-chart") { canvas id: "chart-traffic" }

          div class: "traffic-tops" do
            DashboardTraffic::TOP_LISTS.each do |dimension, title|
              rows = traffic.top(dimension)
              div class: "traffic-top", id: "traffic-#{dimension}" do
                h4 title, class: "traffic-heading"
                if rows.empty?
                  para "Nothing yet.", class: "empty-state"
                else
                  table class: "traffic-table" do
                    tbody do
                      rows.each do |r|
                        tr do
                          td class: "traffic-label" do
                            span class: "traffic-bar", style: "width: #{(r[:share] * 100).round(1)}%"
                            span r[:label], class: "traffic-text", title: r[:label]
                          end
                          td number_with_delimiter(r[:count]), class: "traffic-count"
                          td(r[:share].positive? && r[:share] < 0.005 ? "<1%" : "#{(r[:share] * 100).round}%", class: "traffic-share")
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        else
          para "No visits recorded in the last #{DashboardTraffic::WINDOW_DAYS} days.", class: "empty-state"
        end
      end
    end

    render "admin/dashboard/charts", data: insights.chart_data.merge(traffic: traffic.any_visits? ? traffic.chart_data : [])

    waiting = insights.regulars_waiting
    drifting = insights.drifting
    member_table = proc do |rows, weeks_label, weeks_key, out_of|
      table_for rows.first(12), class: "dash-members" do
        column("Member") { |r| r[:user] }
        column(weeks_label) { |r| "#{r[weeks_key]} of #{out_of}" }
        column("Last order") { |r| r[:last_ordered_at]&.strftime("%-m/%-d") }
        column("Credits") { |r| r[:credit_balance] }
      end
      para "and #{rows.size - 12} more", class: "dash-note" if rows.size > 12
    end

    def get_user_credits(users_ids)
      if users_ids.empty?
        return {}
      end
      # can't send 0 users_ids to :user_credits
      rows = SqlQuery.new(:user_credits, user_ids: users_ids).execute
      Hash[rows.map { |r| [ r["user_id"], r["credit_balance"] ] }]
    end

    details class: "ap-fold", id: "fold-members", "data-ap-open": "wide" do
      summary "Members"
      div class: "dash-row dash-row-thirds" do
        panel insights.ordering_open? ? "Regulars yet to order" : "Regulars who skipped this week", id: "regulars" do
          if waiting.any?
            para "They ordered from at least #{DashboardInsights::REGULAR_MIN} of the last 8 menus and have nothing in for this one.", class: "dash-note"
            member_table.call(waiting, "Last 8 menus", :weeks, 8)
          elsif insights.regulars_count.positive?
            para "Every regular has ordered. Nice.", class: "empty-state"
          else
            para "No regulars yet: nobody has ordered from #{DashboardInsights::REGULAR_MIN} of the last 8 menus.", class: "empty-state"
          end
        end

        panel "Drifting away", id: "drifting" do
          if drifting.any?
            para "Used to order most weeks, then nothing for the last four menus. Worth a hello.", class: "dash-note"
            member_table.call(drifting, "8 menus before", :prior_weeks, 8)
          else
            para "Nobody has dropped off lately.", class: "empty-state"
          end
        end
      end

      columns do
        column do
          panel "New Credits - last 2 weeks" do
            credit_items = CreditItem.order("id desc").where("created_at > ?", 2.weeks.ago).includes(:user).limit(20)
            table_for credit_items do
              column ("user") { |ci| ci.user }
              column ("Amount") { |ci| ci.quantity }
              column ("Credit Added At") { |ci| ci.created_at }
            end
          end
        end

        column do
          panel "Credit balance < 4", id: "low-credit" do
            users = Hash[User.find(low_credit_users.map { |r| r["user_id"] }).map { |u| [ u.id, u ] }]
            para "Subscribers with low credit balance who ordered in the last 30 days.", class: "dash-note"
            table_for low_credit_users do
              column ("user") { |r| users[r["user_id"]] }
              column ("balance") { |r| r["credit_balance"] }
              column ("menu") { |r| r["last_menu_name"] }
            end
          end
        end
      end

      columns do
        unless special_requests.any?
          column do
            special_requests_panel.call
          end
        end

        column do
          panel "New Users - last 2 weeks" do
            users = User.unscoped.receive_weekly_menu.where("created_at > ?", 2.weeks.ago).includes(:credit_items, orders: { order_items: :item }).order("created_at desc").limit(20)
            credits = get_user_credits(users.map(&:id))
            table_for users do
              column ("user") { |u| u }
              column ("balance") { |u| credits[u.id] }
              column ("Created At") { |u| u.created_at }
            end
          end
        end

        column do
          panel "New Mailing List - last 2 weeks" do
            # reorder: User's default scope sorts by name, so a plain .order would
            # only break ties and the limit would keep the alphabetically first 20.
            users = User.mailing_list.where("created_at > ?", 2.weeks.ago).reorder(created_at: :desc).limit(20)
            table_for users do
              column ("user") { |u| u }
              column ("Created At") { |u| u.created_at }
            end
          end
        end
      end
    end

    details class: "ap-fold", id: "fold-tools", "data-ap-open": "wide" do
      summary "Tools"
      panel "New website", id: "new-website" do
        homepage_setting = Setting.find_by(var: "homepage")
        para do
          strong "Homepage: "
          text_node Setting.marketing_live? ? "Marketing site (live)" : "Menu (live)"
        end
        div class: "ap-tools" do
          if current_active_admin_user.preview_marketing?
            text_node button_to("Stop preview", "/admin/dashboard/stop_marketing_preview", method: :post)
          else
            text_node button_to("Preview new site", "/admin/dashboard/start_marketing_preview", method: :post)
          end
          settings_link = homepage_setting ? admin_setting_path(homepage_setting) : admin_settings_path
          a "Go live: set homepage to “marketing” in Settings", href: settings_link, class: "ap-note"
        end
      end

      panel "Jobs & Tools", id: "jobs-tools" do
        ul class: "ap-tools ap-tools-list" do
          li do
            text_node button_to("Queue demo job", "/admin/dashboard/enqueue_queue_demo", method: :post)
            span "A 20-second job to check Solid Queue.", class: "ap-note"
          end
          li do
            text_node button_to("Send test emails", "/admin/dashboard/send_test_emails", method: :post)
            span "Every email type, to #{User.kyle&.email || 'kyle'}.", class: "ap-note"
          end
          li do
            a "Jobs monitor", href: "/jobs", target: "_blank", class: "ap-btn"
            if Rails.env.development?
              a "Letter Opener", href: "/letter_opener", target: "_blank", class: "ap-btn"
              a "Mailer previews", href: "/rails/mailers", target: "_blank", class: "ap-btn"
              a "Routes", href: "/rails/info/routes", target: "_blank", class: "ap-btn"
            end
          end
        end
      end

      panel "Recently updated content" do
        versions = PaperTrail::Version.order("id desc").limit(20).includes(:item)
        # whodunnit is a free-form string; a console script or a deleted user
        # won't resolve, and that must not take the dashboard down.
        users = User.where(id: versions.map(&:whodunnit).compact).index_by { |u| u.id.to_s }
        table_for versions do
          column ("Version") { |v| link_to(v.id, admin_version_path(v.id)) }
          column ("Object") { |v| v.item }
          column ("Type") { |v| v.item_type.underscore.humanize }
          column ("Modified at") { |v| v.created_at }
          column ("User") do |v|
            users[v.whodunnit]&.name.presence || "whodunnit: \"#{v.whodunnit}\""
          end
        end
      end
    end
  end # content
end
