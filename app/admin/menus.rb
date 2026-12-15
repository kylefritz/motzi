ActiveAdmin.register Menu do
  menu priority: 2, label: "🍞 Menus"
  permit_params :name, :menu_note, :subscriber_note, :week_id, :day_of_note, :menu_type, :max_per_order
  includes :pickup_days, menu_items: [ :item ]
  config.sort_order = "LOWER(week_id) desc"

  actions :all, except: [ :destroy ]

  filter :items
  filter :name
  filter :subscriber_note
  filter :week_id
  filter :menu_note
  filter :day_of_note

  scope :all, default: true
  scope("current menu") { |scope| scope.where(id: Setting.menu_id) }
  scope("emailed") { |scope| scope.where("emailed_at is not null") }
  scope("not emailed") { |scope| scope.where("emailed_at is null") }
  scope("holiday menus") { |scope| scope.holiday }
  scope("pre-order menus") { |scope| scope.preorder }

  # create big buttons on every menu page
  action_item :preview, except: [ :index, :new ] do
    if params[:id].present?
      link_to "Preview Menu", menu_path(params[:id]), target: "_blank"
    end
  end


  # A compact list: one line per menu. Sales are on each menu's page; the
  # index used to render every item, a sales table and the pickup days per row.
  config.per_page = 50

  index do
    order_counts = Order.where(menu_id: collection.map(&:id)).group(:menu_id).count

    id_column
    column :name do |menu|
      span auto_link(menu)
      status_tag "Current", class: "yes" if menu.current?
      status_tag "Holiday", class: "orange holiday-tag" if menu.holiday?
      status_tag "Pre-order", class: "orange holiday-tag" if menu.preorder?
    end
    column :week_id do |menu|
      span menu.week_id, title: "Week of #{Time.zone.from_week_id(menu.week_id).strftime('%a %-m/%-d')}"
      if menu.week_mismatch?
        status_tag "Pickups in #{menu.pickup_week_id}", class: "week-mismatch red",
                   title: menu.week_mismatch_message
      end
    end
    column :pickup_days do |menu|
      menu.pickup_days.map(&:day_abbr).join(", ")
    end
    column :items do |menu|
      menu.menu_items.size
    end
    column :orders do |menu|
      count = order_counts.fetch(menu.id, 0)
      count.zero? ? "0" : link_to(count, admin_orders_path(q: { menu_id_eq: menu.id }))
    end
    column :emailed_at do |menu|
      menu.emailed_at&.strftime("%a %-m/%-d/%y")
    end
    actions defaults: false do |menu|
      item "View", admin_menu_path(menu), class: "member_link"
      item "Edit", edit_admin_menu_path(menu), class: "member_link"
      item "Preview", menu_path(menu), target: "_blank", class: "member_link"
    end
  end

  form do |f|
    # Weeks a menu of each type already exists for, e.g. { "26w38" => ["regular"] }.
    def weeks_taken(menu)
      Menu.where.not(id: menu.id).pluck(:week_id, :menu_type)
          .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
    end

    # Empty regular menus holding this week or a later one, by week. A blank
    # draft at 26w46 once pushed the next new menu to 26w47 without a word.
    def empty_drafts(menu)
      Menu.regular.where.not(id: menu.id).where("week_id >= ?", Time.zone.now.week_id)
          .select(&:draft?).index_by(&:week_id)
    end

    # Options for the week picker (WeekPicker). Each carries data-taken so the
    # picker re-disables weeks when the menu type changes; disabled is set
    # server-side for the current type.
    def week_options(menu, taken, drafts)
      week_ids = WeekPicker.week_ids(count: 11)
      week_ids.push(menu.week_id) if menu.week_id.present?
      week_ids.uniq.sort_by { |w| WeekPicker.sunday(w) }.map do |w|
        types_taken = taken[w] || []
        labels = types_taken.map { |type| type == "regular" && drafts[w] ? "empty draft ##{drafts[w].id}" : type }
        WeekPicker.option(w, note: labels.any? ? "has #{labels.join(', ')}" : nil, taken: types_taken,
                             disabled: types_taken.include?(menu.menu_type))
      end
    end

    def default_week_id(menu, taken)
      return menu.week_id if menu.week_id.present?
      WeekPicker.week_ids(count: 11).find { |w| !(taken[w] || []).include?(menu.menu_type) }
    end

    def week_locked_hint(menu)
      reasons = []
      reasons << "was emailed to subscribers on #{menu.emailed_at.strftime('%-m/%-d')}" if menu.emailed_at.present?
      reasons << "has #{pluralize(menu.orders.count, 'order')}" if menu.orders.exists?
      "Locked because this menu #{reasons.to_sentence}. To build a menu for a different week, " \
        "#{link_to('create a new menu', new_admin_menu_path)} and use “Copy from” to pull in these items.".html_safe
    end

    menu = f.object
    taken = weeks_taken(menu)
    drafts = menu.week_locked? ? {} : empty_drafts(menu)

    if menu.week_mismatch?
      para menu.week_mismatch_message, class: "flash flash_alert week-mismatch"
    end
    if menu.new_record? && drafts.any?
      div class: "flash flash_alert empty-drafts" do
        drafts.values.sort_by(&:week_id).each do |draft|
          para do
            text_node "#{draft.week_id} already has an empty menu (##{draft.id}), so it's not in the week list below. " \
                      "If this new menu is for that week, "
            a "fill in that one instead", href: edit_admin_menu_path(draft)
            text_node " or "
            a "delete it", href: admin_menu_path(draft)
            text_node " first."
          end
        end
      end
    end

    inputs do
      input :menu_type, as: :select,
            collection: [ [ "Regular", "regular" ], [ "Holiday", "holiday" ],
                          [ "Pre-order (pizza night: pickup times, toppings)", "preorder" ] ],
            include_blank: false
      if menu.week_locked?
        input :week_id, as: :string, input_html: { disabled: true }, hint: week_locked_hint(menu)
      else
        input :week_id, as: :select, collection: week_options(menu, taken, drafts), include_blank: false,
              selected: default_week_id(menu, taken),
              input_html: { data: WeekPicker.select_data(type_source: "menu_menu_type") },
              wrapper_html: { "data-whats-new": "week-picker" }
      end
      input :name
      para style: "margin-left: 20%; padding-left: 8px" do
        text_node "You can use "
        a("markdown", href: "https://wordpress.com/support/markdown-quick-reference/", target: "_blank")
        text_node "to give the notes nice formatting!"
      end
      input :subscriber_note
      input :menu_note
      input :day_of_note, placeholder: "Included in reminder emails sent out on pickup day"
    end
    inputs "Pre-orders (pizza night)" do
      para "For pre-order menus only. The menu shows up at #{preorder_url} and in the weekly menu email by itself; " \
           "online ordering opens when that week's regular menu is emailed and closes at each pickup day's " \
           "order deadline (set that before service, so walk-ups go on Square).",
           style: "margin-left: 20%; padding-left: 8px; color: #6B615B"
      input :max_per_order, hint: "e.g. 2 pizzas per order. Blank for no limit."
    end
    actions
    render "admin/menus/week_picker_script" unless menu.week_locked?
  end

  show do |menu|
    attributes_table do
      row :week_id do
        span menu.week_id
        status_tag "Current", class: "yes" if menu.current?
        if menu.week_mismatch?
          para menu.week_mismatch_message, class: "flash flash_alert week-mismatch"
        end
      end
      row :emailed_at do
        if menu.preorder?
          render "preorder_status", menu: menu
        elsif menu.holiday?
          render "holiday_open", menu: menu
        else
          render "email", { menu: menu }
        end
      end
      row :send_test_email do
        if menu.preorder? && menu.emails_on_its_own?
          button_to("Send yourself a test pizza email", test_email_admin_menu_path(menu), method: :post)
        elsif menu.preorder?
          em "Pre-order menus don't send their own email: they're added to the weekly menu email for their week."
        elsif menu.holiday?
          em "Holiday menus don't send emails — announce in the regular weekly menu's subscriber note."
        else
          button_to("Send yourself a test menu email", test_email_admin_menu_path(menu), method: :post)
        end
      end
      row :created_at
      row :updated_at
    end

    # The React menu builder (app/javascript/packs/builder), full width
    panel "Menu builder", id: "menu-builder" do
      render "builder"
    end

    panel "Notes", id: "menu-notes" do
      notes = { "Subscriber note" => [ menu.subscriber_note, :subscriber_note_html ],
                "Menu note" => [ menu.menu_note, :menu_note_html ],
                "Day-of note" => [ menu.day_of_note, :day_of_note_html ] }
      notes.each do |label, (text, html_method)|
        if text.blank?
          para do
            strong "#{label}: "
            em "none"
          end
        else
          html = menu.public_send(html_method)
          details do
            summary do
              strong "#{label}: "
              # the start of the note as members read it (no markdown marks)
              text_node truncate(strip_tags(html).squish, length: 80)
            end
            div html
          end
        end
      end
      para link_to("Edit notes", edit_admin_menu_path(menu))
    end

    if menu.preorder?
      panel "Pre-order setup", id: "preorder-setup" do
        para do
          a "Open Ezra's pizza kitchen for this week (/admin/pizza)", href: pizza_kitchen_week_path(menu),
            id: "pizza-kitchen-link"
        end
        render "admin/menus/preorder_setup", menu: menu
      end
      panel "Pickup list", id: "preorder-pickup-list" do
        render "admin/menus/preorder_pickup_list", menu: menu
      end
    end

    panel "Sales" do
      render "admin/menus/sales", { menu: menu }
    end

    active_admin_comments

    panel "Orders" do
      render "admin/menus/what_to_bake", { menu: menu }
    end

    panel "Danger Zone", class: "danger-zone" do
      para "Menus without orders can be deleted. To delete a menu that has orders, delete its orders first.", style: "color: #888; margin-bottom: 12px"
      if menu.current?
        para "This is the current menu and cannot be deleted.", style: "color: #888"
      elsif menu.orders.any?
        para do
          a "Show #{menu.orders.count} orders",
            href: admin_orders_path(q: { menu_id_eq: menu.id }),
            class: "action-disabled"
        end
      else
        para do
          a "Delete Menu", href: delete_menu_admin_menu_path(menu),
            'data-method': :post,
            'data-confirm': "Delete \"#{menu.name}\"? This cannot be undone.",
            class: "action-danger"
        end
      end
    end

    # The 10 most recent; a menu sends ~1,000 emails (up to ~2,600), which made
    # this page close to 1 MB. The rest are on the Emails page, filtered to it.
    panel "Emails", "data-whats-new": "menu-emails-recent" do
      email_count = menu.messages.count
      emails = menu.messages.includes(:user).order(sent_at: :desc).limit(10).to_a
      if email_count > emails.size
        para class: "ap-show-all" do
          text_node "Showing the #{emails.size} most recent of #{email_count} emails. "
          a "Show all #{email_count} emails", href: admin_emails_path(q: { menu_id_eq: menu.id })
        end
      end
      table_for emails do
        column :mailer
        column :subject
        column :to do |email|
          div auto_link email.user, email.to
        end
        column :user do |email|
          div auto_link email.user
        end
        column :sent_at
        column :opened_at
        column :clicked_at
      end
    end

    if EmailArchive.available? && menu.created_at < EmailArchive.cutoff
      panel "Archived emails (sent before #{EmailArchive.cutoff.strftime('%b %Y')})" do
        rows = EmailArchive.load_for_admin(menu_id: menu.id) { |archive| archive.for_menu(menu) }
        render partial: "admin/email_archive/rows", locals: { rows: rows }
      end
    end
  end

  #
  # action to make this menu "current" & email it to subscribers
  #
  # A pre-order menu is emailed only in a week with no regular menu
  # (Menu#emails_on_its_own?); it stays on its own page afterwards.
  member_action :email_menu, method: :post do
    num_emails = resource.publish_to_subscribers!
    notice = resource.record_publish!(num_emails, by: current_admin_user)

    redirect_to(resource.preorder? ? resource_path : collection_path, notice: notice)
  rescue Menu::PublishError => e
    redirect_to resource_path, alert: e.message
  end

  member_action :open_for_orders, method: :post do
    resource.open_for_orders!
    notice = "#{resource.name} is now open for pre-orders. Announce it in your next regular menu subscriber note."
    ActivityEvent.log(
      action: "menu_opened_for_orders",
      week_id: resource.week_id,
      description: notice,
      metadata: { menu_id: resource.id },
      user: current_admin_user
    )
    redirect_to resource_path, notice: notice
  rescue => e
    redirect_to resource_path, alert: e.message
  end

  member_action :test_email, method: :post do
    menu = resource
    MenuMailer.with(menu: menu, user: current_user).weekly_menu_email.deliver_later

    notice = "Menu '#{menu.name}' was emailed to #{current_user.email}"
    ActiveAdmin::Comment.create(body: notice,
                                namespace: "admin",
                                resource: menu,
                                author: current_admin_user)

    redirect_to resource_path, notice: notice
  end

  member_action :delete_menu, method: :post do
    menu = resource
    if menu.current?
      redirect_to resource_path, alert: "Can't delete the current menu"
      return
    end

    if menu.orders.any?
      redirect_to resource_path, alert: "Can't delete — menu has #{menu.orders.count} orders"
      return
    end

    name = menu.name
    ActiveAdmin::Comment.where(resource: menu).delete_all
    menu.destroy!

    redirect_to collection_path, notice: "Menu \"#{name}\" has been deleted"
  end

  member_action :copy_from, method: :post do
    @menu = resource
    original_menu = Menu.find(params[:original_menu_id])

    @menu.copy_from(
      original_menu,
      copy_subscriber_note: params[:copy_subscriber_note] == "1",
      copy_menu_note: params[:copy_menu_note] == "1",
      copy_day_of_note: params[:copy_day_of_note] == "1"
    )

    notice = "Copied from menu #{params[:original_menu_id]}"
    ActiveAdmin::Comment.create(body: notice,
                                namespace: "admin",
                                resource: @menu,
                                author: current_admin_user)

    ActivityEvent.log(
      action: "menu_copied",
      week_id: @menu.week_id,
      description: "Copied menu from '#{original_menu.name}' to '#{@menu.name}'",
      metadata: { menu_id: @menu.id, original_menu_id: original_menu.id },
      user: current_admin_user
    )

    redirect_to resource_path, notice: notice
  end

  #
  # menu builder actions, could be own controller...
  #
  member_action :menu_builder do
    @menu = resource
    render "admin/menus/menu_builder", formats: [ :json ]
  end

  # Add an item that exists. A duplicate is a 422 with words, not a second row.
  member_action :menu_item, method: :post do
    @menu = resource
    result = MenuItemAdder.call(menu: @menu, item: Item.find_by(id: params[:item_id]), **builder_add_options)
    render_builder_or_errors(result)
  end

  # Make a brand-new item and put it on this menu in one go (multipart, for the
  # photo), like the pizza kitchen's "add a pizza".
  member_action :create_item, method: :post do
    @menu = resource
    image = params[:image] if params[:image].is_a?(ActionDispatch::Http::UploadedFile)
    result = MenuItemAdder.call(menu: @menu, item_attributes: params.permit(:name, :description, :price, :credits, :stock),
                                image: image, **builder_add_options)
    render_builder_or_errors(result)
  end

  # Menus for the builder's "Copy from a past menu"
  member_action :copy_sources do
    @sources = Menu.unscoped.includes(:pickup_days).where.not(id: resource.id).order("LOWER(week_id) desc").limit(100).to_a
    @item_counts = MenuItem.where(menu_id: @sources.map(&:id)).group(:menu_id).count
    @suggested = @sources.find do |menu|
      menu.menu_type == resource.menu_type && menu.week_id.downcase < resource.week_id.downcase && @item_counts[menu.id]
    end
    render "admin/menus/copy_sources", formats: [ :json ]
  end

  # TODO: should use DELETE instead of POST but axios doesn't send body
  # https://blog.liplex.de/send-body-with-axios-delete-request/
  member_action :remove_menu_item_pickup_day, method: :post do
    # Only this menu's days. A second click (already removed) is a 404, not a
    # NoMethodError on nil.
    menu_item = resource.menu_items.find(params[:menu_item_id])
    menu_item.menu_item_pickup_days.find_by!(pickup_day_id: params[:pickup_day_id]).destroy!

    @menu = resource
    render "admin/menus/menu_builder", formats: [ :json ]
  end

  member_action :remove_menu_item, method: :post do
    @menu = Menu.find(params[:id])
    MenuItem.where(menu: @menu, item_id: params[:item_id]).destroy_all

    render "admin/menus/menu_builder", formats: [ :json ]
  end

  member_action :remove_menu_items, method: :post do
    @menu = Menu.find(params[:id])
    MenuItem.where(menu: @menu).destroy_all

    render "admin/menus/menu_builder", formats: [ :json ]
  end

  controller do
    private

    # What the builder sends along with an item to add. JSON arrives
    # snake_cased by olive_branch; the multipart create_item form sends the
    # same names, with booleans as "true"/"false".
    def builder_add_options
      boolean = ActiveModel::Type::Boolean.new
      limits = params[:limits].respond_to?(:to_unsafe_h) ? params[:limits].to_unsafe_h : {}
      {
        subscriber: boolean.cast(params[:subscriber]),
        marketplace: boolean.cast(params[:marketplace]),
        pay_what_you_can: boolean.cast(params[:pay_what_you_can]),
        pickup_day_ids: Array(params[:pickup_day_ids]),
        limits: limits.transform_values { |limit| limit.presence&.to_i },
        weekly_limit: params[:weekly_limit].presence&.to_i,
        limit_type: params[:limit_type].presence,
        sort_order: params[:sort_order].presence&.to_i
      }
    end

    def render_builder_or_errors(result)
      if result.ok?
        @added_menu_item = result.menu_item
        render "admin/menus/menu_builder", formats: [ :json ]
      else
        render json: { error: result.error, errors: result.errors }.compact, status: :unprocessable_content
      end
    end

    public

    def create
      super do |success, failure|
        success.html do
          if resource.persisted?
            ActivityEvent.log(
              action: "menu_created",
              week_id: resource.week_id,
              description: "Menu '#{resource.name}' created for #{resource.week_id}",
              metadata: { menu_id: resource.id },
              user: current_admin_user
            )
          end
          redirect_to resource_path
        end
      end
    end
  end
end
