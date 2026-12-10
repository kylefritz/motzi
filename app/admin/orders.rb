include PriceHelper
ActiveAdmin.register Order do
  menu priority: 4
  permit_params :comments, :menu_id, :user_id
  includes :menu, :user, order_items: [ :item, :pickup_day ]

  # Member, menu and comments. Stripe fields, pickup times and the Ahoy visit
  # (an analytics link with tens of thousands of options) aren't edited here.
  form do |f|
    f.semantic_errors(*f.object.errors.attribute_names)
    f.inputs do
      f.input :user_id, as: :user_picker, label: "Member"
      f.input :menu_id, as: :select, label: "Menu",
        collection: Menu.reorder(week_id: :desc, id: :desc).select(:id, :week_id, :name).map { |m| [ "#{m.week_id} · #{m.name}", m.id ] }
      f.input :comments
    end
    f.actions
  end

  scope :all, default: true
  scope("current menu") { |scope| scope.where(menu_id: Setting.menu_id) }
  scope :subscriber
  scope :marketplace
  scope :with_comments

  filter :user_id_equals
  filter :comments
  filter :menu
  filter :items
  filter :stripe_charge_amount

  csv do
    column(:order_id) { |order| order.id }
    column :menu_id
    column :user_id
    column(:user_email) { |order| order.user.email_list }
    column(:items) { |order| order.item_list }
    column :stripe_charge_amount
    column :retail_price
    column :created_at
  end

  # 28k orders: the global 250 a page made this index about 25,000px tall.
  config.per_page = 50

  index do
    selectable_column
    column :menu do |order|
      div auto_link(order.menu)
      a "##{order.id}", href: resource_path(order), class: "ap-ref", title: "Order ##{order.id}"
    end
    column :user
    column :items do |order|
      render partial: "admin/orders/order", locals: { order: order }
    end
    column(:comments, &:comments_html)
    column :created_at
    # Stripe orders show what was paid, then the retail price and the difference
    column :paid do |order|
      if order.stripe_charge_amount.present?
        a number_to_currency(order.stripe_charge_amount), href: "https://dashboard.stripe.com/payments/#{order.stripe_charge_id}", target: "_blank", title: "via Stripe"
        if order.stripe_receipt_url.present?
          text_node " "
          a "Receipt", href: order.stripe_receipt_url, target: "_blank", title: "Stripe Receipt"
        end
        div class: "ap-retail" do
          span "Retail #{number_to_currency(order.retail_price)} "
          text_node price_diff(order.retail_price, order.stripe_charge_amount)
        end
      else
        span "#{order.credits} cr"
      end
    end
    actions defaults: false do |order|
      item "View", resource_path(order), class: "member_link"
      if order.menu_id == Setting.menu_id
        item "Update", current_menu_url(uid: order.user.hashid, ignoredeadline: true), target: "_blank", class: "member_link"
      else
        item "Edit", edit_resource_path(order), class: "member_link"
      end
      item "Delete", resource_path(order), method: :delete, data: { confirm: "Delete Order?" }, class: "member_link"
    end
  end

  show do
    attributes_table do
      row :user
      row :menu
      row :comments
      row :order_items do |order|
        render partial: "admin/orders/order", locals: { order: order }
      end
      row :pickup_day
      row :stripe_receipt_url do |order|
         a order.stripe_receipt_url, href: order.stripe_receipt_url, target: "_blank", title: "Stripe Receipt"
      end
      row :stripe_charge_amount do |order|
        number_to_currency(order.stripe_charge_amount)
      end
      row :stripe_charge_id
      row :created_at
      row :updated_at
    end

    # A member's schedule changed: move what they pick up on one day to
    # another day on the same menu. Pizza orders move from the pizza kitchen.
    days_with_items = order.pickup_days_with_items
    other_days = order.menu.pickup_days.to_a
    if !order.menu.preorder? && days_with_items.any? && other_days.size > 1
      panel "Move to another pickup day", "data-whats-new": "move-pickup-day" do
        form action: move_pickup_day_admin_order_path(order), method: :post, class: "ap-move-pickup-day" do
          input type: "hidden", name: "authenticity_token", value: form_authenticity_token
          input type: "hidden", name: "_method", value: "patch"
          if days_with_items.size == 1
            input type: "hidden", name: "from", value: days_with_items.first.id
            para "Picks up #{days_with_items.first.long_name}. Move to:", class: "ap-note"
          else
            label "From", for: "move-from"
            select name: "from", id: "move-from" do
              days_with_items.each { |day| option day.long_name, value: day.id }
            end
            label "To", for: "move-to"
          end
          # Preselect the first day they don't already pick up on
          suggested = other_days.find { |day| !days_with_items.include?(day) }
          select name: "to", id: "move-to" do
            other_days.each do |day|
              attrs = { value: day.id }
              attrs[:selected] = "selected" if day == suggested
              option day.long_name, **attrs
            end
          end
          div do
            label do
              input type: "checkbox", name: "email", value: "1", checked: true
              text_node " Email them the new day"
            end
          end
          button "Move", type: "submit", class: "ap-btn"
        end
      end
    end

    active_admin_comments
  end

  member_action :move_pickup_day, method: :patch do
    order = resource
    back = admin_order_path(order)
    from = order.menu.pickup_days.find_by(id: params[:from])
    to = order.menu.pickup_days.find_by(id: params[:to])
    return redirect_to(back, alert: "Pick a day on this order's menu.") unless from && to
    return redirect_to(back, notice: "This order is already on #{to.long_name}.") if from == to

    begin
      unusual = order.move_pickup_day!(from: from, to: to)
    rescue ArgumentError => e
      return redirect_to(back, alert: e.message)
    end

    emailed = params[:email] == "1"
    ConfirmationMailer.with(order: order.reload).order_email.deliver_later if emailed
    logger.info "[orders] moved order_id=#{order.id} from=#{from.id} to=#{to.id} emailed=#{emailed}"

    message = "Moved to #{to.long_name}."
    message += " We emailed #{order.user.first_name.presence || 'them'} the new day." if emailed
    message += " Heads up: #{unusual.to_sentence} #{unusual.size == 1 ? "isn't" : "aren't"} usually on the menu that day." if unusual.any?
    redirect_to back, notice: message
  end
end
