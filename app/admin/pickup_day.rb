ActiveAdmin.register PickupDay do
  permit_params :menu_id, :pickup_at, :order_deadline_at, :pickup_end_at, :slot_minutes, :slot_capacity
  # Reached from a menu (its pickup lists, the builder's JSON, the edit page
  # for time slots); nothing links to an index of every day (~270 queries).
  actions :all, except: [ :index ]
  config.batch_actions = false
  menu false

  breadcrumb do
    menu = resource.menu # nil on the new page
    [ link_to("Admin", admin_root_path), menu ? link_to(menu.name, admin_menu_path(menu)) : link_to("Menus", admin_menus_path) ]
  end

  # Pickup time slots (#449) are set here; the menu builder adds the day.
  form do |f|
    local = ->(t) { t&.strftime("%Y-%m-%dT%H:%M") }
    f.semantic_errors(*f.object.errors.attribute_names)
    inputs do
      input :pickup_at, as: :string, input_html: { type: "datetime-local", value: local.(f.object.pickup_at) },
            hint: "For pre-orders: when pickup starts (the first slot)."
      input :order_deadline_at, as: :string, input_html: { type: "datetime-local", value: local.(f.object.order_deadline_at) },
            hint: "Online ordering closes at this time. For pizza night, before service, so walk-ups go on Square."
    end
    inputs "Pickup time slots (pre-order menus)" do
      input :pickup_end_at, as: :string, input_html: { type: "datetime-local", value: local.(f.object.pickup_end_at) },
            hint: "When pickup ends; the last slot starts before this. e.g. 8:30pm"
      input :slot_minutes, label: "Minutes per slot", hint: "e.g. 10"
      input :slot_capacity, label: "Pizzas per slot", hint: "e.g. 2"
    end
    # Cancel goes back to the menu (the default goes to the index, which is off).
    actions do
      action :submit
      cancel_link f.object.menu_id ? admin_menu_path(f.object.menu_id, anchor: "preorder-setup") : admin_menus_path
    end
  end

  # "Move to Thu 12/18" on a member's pickup list row (#608): their items for
  # this date go to the next pickup day of each menu. Noted on their page.
  member_action :move_to_next_day, method: :post do
    user = User.find(params.require(:user_id))
    move = PickupMove.new(user: user, date: resource.pickup_at.to_date)
    label = move.label
    from = resource.pickup_at.strftime("%a %-m/%-d")
    unusual = move.move!

    note = "Moved #{user.name}'s pickup from #{from} to #{label} (pickup list)"
    ActiveAdmin::Comment.create(body: note, namespace: "admin", resource: user, author: current_admin_user)

    notice = "Moved #{user.name} to #{label}. They're on that day's pickup list now."
    if unusual.any?
      notice += " #{unusual.to_sentence} #{unusual.one? ? "isn't" : "aren't"} on that day's menu, so check you'll have #{unusual.one? ? 'it' : 'them'}."
    end
    redirect_to admin_pickup_day_path(resource), notice: notice
  rescue PickupMove::Error, ArgumentError => e
    redirect_to admin_pickup_day_path(resource), alert: e.message
  end

  controller do
    def update
      update! { admin_menu_path(resource.menu_id, anchor: "preorder-setup") }
    end

    # The menu builder deletes pickup days with DELETE /admin/pickup_days/:id.json.
    # PickupDay refuses when members have order items for the day; say why.
    def destroy
      destroy! do |success, failure|
        success.html { redirect_to admin_menu_path(resource.menu_id) }
        failure.json do
          render json: { error: resource.errors.full_messages.to_sentence }, status: :unprocessable_entity
        end
        failure.html do
          redirect_back fallback_location: admin_menu_path(resource.menu_id),
                        alert: resource.errors.full_messages.to_sentence
        end
      end
    end
  end

  # The pickup list: everyone picking up on this date, across every menu with
  # a pickup day on it. Opened on a phone at the counter and printed on paper.
  # On screen each member is one row with a "Picked up" toggle and the list
  # filters by name as you type (app/javascript/entrypoints/admin_pages.ts;
  # the ticks are saved in that browser only). Ticked rows move down to a
  # "Picked up" section, and "Still to pick up" counts each item the rows
  # not yet ticked are waiting for. Print keeps the table with the Sign
  # column.
  show title: proc { |pd| "#{pd.day_str} #{pd.pickup_at.strftime('%-m/%-d')} pickup list" } do |pickup_day|
    date = pickup_day.pickup_at.to_date
    pickup_days = PickupDay.unscoped
      .on_date(date)
      .order(:pickup_at)
      .includes(:menu)
      .to_a

    rows_hash = {}
    comments = Hash.new { |h, k| h[k] = [] }
    pickup_days.each do |pd|
      pd.menu.orders.includes(:user, order_items: [ :item, :pickup_day ]).each do |order|
        order_items = order.order_items.select { |oi| oi.pickup_day_id == pd.id }
        next if order_items.empty?
        rows_hash[order.user] ||= []
        rows_hash[order.user].concat(order_items)
        comments[order.user] |= [ order ] if order.comments.present?
      end
    end
    rows = rows_hash.sort_by { |user, _| user.sort_key }
    menus = pickup_days.map(&:menu).uniq
    item_total = rows.sum { |_, order_items| order_items.sum(&:quantity) }

    # What each member takes home, by the name the row shows (pay-it-forward
    # isn't picked up). The tally under the list adds up the rows not yet
    # ticked; admin_pages.ts recounts it as rows are ticked.
    to_pick_up = rows.to_h do |user, order_items|
      counts = Hash.new(0)
      order_items.each { |oi| counts[oi.display_name] += oi.quantity unless oi.item.pay_it_forward? }
      [ user, counts ]
    end
    tally = Hash.new(0)
    to_pick_up.each_value { |counts| counts.each { |name, qty| tally[name] += qty } }

    # Previous and next pickup dates among these menus' days
    neighbors = PickupDay.unscoped.where(menu_id: menus.map(&:id)).order(:pickup_at).to_a
                         .uniq { |pd| pd.pickup_at.to_date }
    previous_day = neighbors.select { |pd| pd.pickup_at.to_date < date }.last
    next_day = neighbors.find { |pd| pd.pickup_at.to_date > date }

    # "Move to Thu 12/18" (#608): where each of today's days moves to, nil on
    # a menu's last day of the week and for pizza nights
    move_to = pickup_days.to_h { |pd| [ pd.id, PickupMove.next_day(pd) ] }
    move_highlighted = false

    div class: "ap-pickup-head" do
      div class: "ap-daynav ap-screen-only" do
        if previous_day
          a "← #{previous_day.pickup_at.strftime('%a %-m/%-d')}", href: admin_pickup_day_path(previous_day), class: "ap-btn", rel: "prev"
        end
        if next_day
          a "#{next_day.pickup_at.strftime('%a %-m/%-d')} →", href: admin_pickup_day_path(next_day), class: "ap-btn ap-daynav-next", rel: "next"
        end
      end
      div class: "ap-facts", id: "pickup-facts" do
        div class: "ap-fact" do
          span "Members", class: "ap-fact-label"
          strong rows.size, class: "ap-fact-num"
        end
        div class: "ap-fact" do
          span "Items", class: "ap-fact-label"
          strong item_total, class: "ap-fact-num"
        end
        div class: "ap-fact" do
          span "Pickup", class: "ap-fact-label"
          strong pickup_days.map { |pd| pickup_window(pd) }.uniq.join(", "), class: "ap-fact-num ap-fact-text"
        end
      end
      menus.each do |menu|
        para class: "ap-menu-link" do
          text_node "Menu: "
          a menu.name, href: admin_menu_path(menu)
          if menu.holiday?
            status_tag "Holiday", class: "orange holiday-tag"
          end
        end
      end
    end

    tabs do
      tab :orders do
        if rows.any?
          div class: "ap-pickup-tools ap-screen-only", "data-ap-pickup": date.iso8601 do
            label "Find a name", for: "ap-pickup-filter", class: "ap-visually-hidden"
            input type: "search", id: "ap-pickup-filter", class: "ap-input", placeholder: "Find a name",
                  autocomplete: "off", autocapitalize: "off", autocorrect: "off", spellcheck: "false", enterkeyhint: "search"
            button "Clear", type: "button", class: "ap-btn ap-btn-plain", id: "ap-pickup-clear", hidden: true
            para class: "ap-pickup-status" do
              span "", id: "ap-pickup-shown", "aria-live": "polite"
              span "0 of #{rows.size} picked up", id: "ap-pickup-count", "aria-live": "polite"
              a "Reset", href: "#", id: "ap-pickup-reset", class: "ap-pickup-reset", hidden: true
            end
            para "Ticks are saved on this device only.", class: "ap-note"
          end

          # Members still to come first; ticked rows move down to "Picked up"
          # (admin_pages.ts), with the tally of what's left in between.
          ul class: "ap-pickup ap-screen-only", id: "pickup-rows" do
            rows.each do |user, order_items|
              li class: "ap-pickup-row", "data-ap-name": [ user.last_name, user.first_name, user.email ].compact.join(" "), "data-ap-key": user.id,
                 "data-ap-items": to_pick_up[user].to_json do
                div class: "ap-pickup-who" do
                  div class: "ap-pickup-name" do
                    a [ user.last_name.presence, user.first_name.presence ].compact.join(", ").presence || user.email, href: admin_user_path(user)
                  end
                  div class: "ap-pickup-items" do
                    render partial: "admin/orders/order_items", locals: { order_items: order_items, pickup_days: pickup_days }
                  end
                  comments[user].each do |order|
                    div class: "ap-pickup-comment" do
                      text_node order.comments_html
                    end
                  end
                  targets = order_items.map { |oi| move_to[oi.pickup_day_id] }
                  if targets.all?
                    label = PickupMove.label(targets.uniq)
                    who = user.first_name.presence || user.name
                    # What's New "Show me" pulses the first one
                    attrs = { class: "ap-pickup-move" }
                    attrs.merge!("data-whats-new": "pickup-move") unless move_highlighted
                    move_highlighted = true
                    div attrs do
                      text_node button_to("Move to #{label}", move_to_next_day_admin_pickup_day_path(pickup_day, user_id: user.id),
                                          class: "ap-btn ap-btn-plain ap-move",
                                          form: { class: "ap-move-form" },
                                          data: { confirm: "Move #{who}'s pickup to #{label}? They'll show up on that day's list." })
                    end
                  end
                end
                button "Picked up", type: "button", class: "ap-pick", "aria-pressed": "false"
              end
            end
          end
          para "Everyone has picked up.", class: "ap-pickup-all-done ap-screen-only", id: "ap-pickup-all-done", hidden: true

          div class: "ap-tally ap-screen-only", id: "pickup-tally", "data-whats-new": "pickup-tally" do
            h3 class: "ap-tally-head" do
              span "Still to pick up"
              span "#{tally.values.sum} #{'item'.pluralize(tally.values.sum)}", id: "ap-tally-total", class: "ap-tally-total", "aria-live": "polite"
            end
            ul class: "ap-tally-list" do
              tally.keys.natural_sort.each do |name|
                li class: "ap-tally-row", "data-ap-tally-item": name do
                  span name, class: "ap-tally-name"
                  strong tally[name], class: "ap-tally-count"
                end
              end
            end
          end

          div class: "ap-picked-section ap-screen-only", id: "pickup-done-section", hidden: true do
            h3 class: "ap-tally-head" do
              span "Picked up"
              span "0", id: "ap-picked-count", class: "ap-tally-total"
            end
            ul class: "ap-pickup", id: "pickup-done"
          end
        else
          para "Nobody is picking up on this day yet.", class: "empty-state ap-screen-only"
        end

        # The paper version. data-no-cards: the admin shell's phone layout
        # leaves this table alone.
        table_for rows, id: "pickup-list", class: "ap-print-only", "data-no-cards": true do
          column("Last Name") { |user, _| user.last_name.presence || user.email }
          column("First Name") { |user, _| user.first_name }
          column("Items") do |user, order_items|
            render partial: "admin/orders/order_items", locals: { order_items: order_items, pickup_days: pickup_days }
            comments[user].each do |order|
              div class: "ap-pickup-comment" do
                text_node order.comments_html
              end
            end
            nil
          end
          column("Sign") { "" }
        end
      end

      tab :by_item do
        items_hash = {}
        rows.each do |user, order_items|
          order_items.each do |oi|
            item_name = oi.item.name
            items_hash[item_name] ||= []
            items_hash[item_name].push([ user, oi.quantity ])
          end
        end

        columns do
          items_hash.sort_by { |name, _| name }.each do |item_name, user_rows|
            users = Hash.new(0)
            user_rows.each { |user, qty| users[user.name.downcase] += qty }

            column do
              # Open in the page so it prints and works without the script;
              # admin_pages.ts folds these shut on a phone.
              details class: "ap-item", open: true, "data-ap-open": "wide" do
                summary do
                  h3 "#{item_name} · #{users.values.sum}"
                end
                ol do
                  users.sort_by { |name, _| name }.each do |name, qty|
                    li do
                      span name
                      strong("x#{qty}") if qty > 1
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
