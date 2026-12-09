ActiveAdmin.register PickupDay do
  permit_params :menu_id, :pickup_at, :order_deadline_at, :pickup_end_at, :slot_minutes, :slot_capacity
  menu false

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
    actions
  end

  controller do
    def update
      update! { admin_menu_path(resource.menu_id, anchor: "preorder-setup") }
    end

    # The menu builder deletes pickup days with DELETE /admin/pickup_days/:id.json.
    # PickupDay refuses when members have order items for the day; say why.
    def destroy
      destroy! do |success, failure|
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

  show title: proc { |pd| pd.day_str } do |pickup_day|
    date = pickup_day.pickup_at.to_date
    pickup_days = PickupDay.unscoped
      .on_date(date)
      .order(:pickup_at)

    rows_hash = {}
    pickup_days.each do |pd|
      pd.menu.orders.includes(:user, order_items: :item).each do |order|
        order_items = order.order_items.select { |oi| oi.pickup_day_id == pd.id }
        next if order_items.empty?
        rows_hash[order.user] ||= []
        rows_hash[order.user].concat(order_items)
      end
    end
    rows = rows_hash.sort_by { |user, _| user.sort_key }

    pickup_days.map(&:menu).uniq.each do |menu|
      para do
        text_node "Menu: "
        a menu.name, href: admin_menu_path(menu)
        if menu.holiday?
          status_tag "Holiday", color: "orange", class: "holiday-tag"
        end
      end
    end

    tabs do
      tab :orders do
        table_for rows, id: "pickup-list" do
          column("Last Name") { |user, _| user.last_name.presence || user.email }
          column("First Name") { |user, _| user.first_name }
          column("Items") do |user, order_items|
            render partial: "admin/orders/order_items", locals: { order_items: order_items, pickup_days: pickup_days }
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
              h3 item_name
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
