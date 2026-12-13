ActiveAdmin.register User do
  menu priority: 5
  permit_params :first_name, :last_name, :email, :additional_email, :is_admin, \
    :receive_weekly_menu, :receive_havent_ordered_reminder, :receive_day_of_reminder, \
    :mailing_list, :phone, :password, :pizza_chef, :free_pizza
  config.sort_order = "LOWER(first_name), LOWER(last_name)"
  # The index is the member search (its most common use), so pages stay short.
  config.per_page = 50

  filter :first_name
  filter :last_name
  filter :email
  filter :additional_email
  filter :phone
  filter :mailing_list
  filter :receive_weekly_menu
  filter :receive_havent_ordered_reminder
  filter :receive_day_of_reminder

  scope :all, default: true
  scope :receive_weekly_menu
  scope :receive_havent_ordered_reminder
  scope :receive_day_of_reminder
  scope :spam
  scope :owners
  scope :admin

  # No batch delete: users are deleted one at a time (only without orders, see
  # #destroy below) or from Advanced > Spam.
  batch_action :destroy, false

  # The user picker on the credit item and order forms
  # (app/javascript/packs/userPicker): GET /admin/users/search.json?q=meg,
  # or ?ids=12 to show a prefilled member. UserSearch has the ranking.
  collection_action :search, method: :get do
    render json: UserSearch.call(query: params[:q], ids: params[:ids].presence && params[:ids].to_s.split(","))
  end

  # Title bar on a member's page: Order for, Resend menu email, Edit, in that
  # order. Delete moved to the "Danger zone" panel at the bottom of the page.
  config.remove_action_item(:edit)
  config.remove_action_item(:destroy)

  action_item :order, except: [ :index, :new ] do
    if params[:id].present?
      user = User.find(params[:id])
      link_to "Order for", current_menu_url(uid: user.hashid, ignoredeadline: true), target: "_blank", class: "ap-action-primary"
    end
  end
  action_item :resend_menu, except: [ :index, :new ] do
    if params[:id].present?
      link_to("Resend menu email", resend_menu_admin_user_path(params[:id]), { method: :post, data: { confirm: "Resend menu email?" } })
    end
  end
  action_item :edit, only: :show do
    link_to "Edit", edit_resource_path(resource)
  end

  # One row per member: who they are, how to reach them, their balance and
  # when they last ordered. Credits and last order are one grouped query each
  # for the page, not one per row. Delete and "Resend menu" are on the
  # member's page.
  index do
    ids = collection.map(&:id)
    credits = if ids.any?
      SqlQuery.new(:user_credits, user_ids: ids).execute.to_h { |r| [ r["user_id"], r["credit_balance"] ] }
    else
      {}
    end
    last_orders = Order.where(user_id: ids).group(:user_id).maximum(:created_at)

    selectable_column
    column "Name", sortable: :first_name do |user|
      # What's New "Member list on a phone" lands on the first member
      link = { href: admin_user_path(user), class: "ap-name" }
      link.merge!("data-whats-new": "member-cards") if user.id == ids.first
      a user.name, link
      status_tag "admin", class: "yes ap-tag" if user.is_admin?
      status_tag "pizza chef", class: "yes ap-tag" if user.pizza_chef?
    end
    column :email do |user|
      div mail_to(user.email)
      small user.additional_email if user.additional_email.present?
    end
    column :phone do |user|
      if user.phone.present?
        a number_to_phone(user.phone), href: "tel:#{user.phone.gsub(/[^\d+]/, '')}"
      end
    end
    column("Credits") do |user|
      balance = credits[user.id]
      span balance, class: ("ap-zero" if balance.to_i.zero?)
    end
    column("Emails") { |user| email_pref_tags(user, short: true) }
    column("Last order") { |user| ago_tag(last_orders[user.id]) }
    actions defaults: false do |user|
      item "Order for", current_menu_url(uid: user.hashid, ignoredeadline: true), target: "_blank", class: "member_link", title: "Order for this user"
      item "Edit", edit_admin_user_path(user), class: "member_link"
    end
  end

  form do |f|
    inputs "Details" do
      input :first_name
      input :last_name
      input :email
      input :additional_email
      input :phone
      input :mailing_list
    end
    inputs "Email Preferences" do
      input :receive_weekly_menu
      input :receive_havent_ordered_reminder
      input :receive_day_of_reminder
    end
    inputs "Pizza kitchen" do
      input :pizza_chef, label: "Pizza chef",
            hint: "Opens the pizza kitchen at /admin/pizza (Menu, Prep, Orders, Accounting). Not /admin."
      input :free_pizza, label: "Free pizza",
            hint: "Their pizza orders can be on the house: the Pizza tab offers \"On the house\" instead of paying. " \
                  "Comped orders stay in their account but out of the chef's sales and payout.",
            input_html: { "data-whats-new": "free-pizza" }
    end
    inputs "Danger Zone" do
      input :password
      input :is_admin
    end
    actions
  end

  show do |user|
    order_count = user.orders.count
    last_order_at = user.orders.maximum(:created_at)
    balance = user.credits
    # "Show all" links keep each other's state (?ledger=all&orders=all)
    show_all_path = ->(key) do
      admin_user_path(user, request.query_parameters.slice("ledger", "orders", "emails", "versions").merge(key => "all"))
    end
    show_all = ->(key, shown, total, noun) do
      next if shown >= total
      para class: "ap-show-all" do
        text_node "Showing the #{shown} most recent #{noun}. "
        a "Show all #{total} #{noun}", href: show_all_path.(key)
      end
    end

    panel "At a glance", id: "at-a-glance" do
      div class: "ap-facts" do
        div class: "ap-fact ap-fact-lead" do
          span "Credits", class: "ap-fact-label"
          strong balance, class: "ap-fact-num", id: "credit-balance"
        end
        div class: "ap-fact" do
          span "Orders", class: "ap-fact-label"
          strong order_count, class: "ap-fact-num"
          span(last_order_at ? "last #{time_ago_in_words(last_order_at)} ago" : "none yet", class: "ap-fact-detail")
        end
        # comp links given to them (CompLink): what's left to spend
        if user.comp_links.exists?
          div class: "ap-fact", id: "comp-balance", "data-whats-new": "comp-balance" do
            span "Comp left", class: "ap-fact-label"
            strong number_to_currency(user.comp_balance("bakery") + user.comp_balance("pizza")), class: "ap-fact-num"
            span(%w[bakery pizza].map { |kind| "#{number_to_currency(user.comp_balance(kind))} #{kind}" }.join(" · "),
                 class: "ap-fact-detail")
          end
        end
        div class: "ap-fact" do
          span "Member since", class: "ap-fact-label"
          strong user.created_at.strftime("%b %Y"), class: "ap-fact-num"
          span user.created_at.strftime("%b %-d, %Y"), class: "ap-fact-detail"
        end
      end
      div class: "ap-contact" do
        if user.is_admin? || user.pizza_chef? || user.free_pizza? || user.no_email?
          div class: "ap-contact-tags" do
            status_tag "admin", class: "yes ap-tag" if user.is_admin?
            status_tag "pizza chef", class: "yes ap-tag" if user.pizza_chef?
            status_tag "free pizza", class: "yes ap-tag" if user.free_pizza?
            status_tag "no email", class: "ap-tag" if user.no_email?
          end
        end
        if user.phone.present?
          a number_to_phone(user.phone), href: "tel:#{user.phone.gsub(/[^\d+]/, '')}", class: "ap-btn"
        end
        a user.email, href: "mailto:#{user.email}", class: "ap-btn ap-btn-plain"
        if user.additional_email.present?
          a user.additional_email, href: "mailto:#{user.additional_email}", class: "ap-btn ap-btn-plain"
        end
      end
      div(class: "ap-prefs") { text_node email_pref_tags(user) }
    end

    # The most common edit in admin (about 130 a quarter), so it sits at the
    # top. The form is the React island in packs/credits; it reloads the page,
    # which brings the new balance up in "At a glance".
    panel "Add credits", id: "add-credits", class: "ap-add-credit" do
      render partial: "admin/credit_items/form", locals: { member_name: user.first_name.presence || user.name }
    end

    panel "Orders", id: "orders" do
      orders = user.orders.includes(:menu, order_items: [ :item, :pickup_day ]).order(created_at: :desc)
      orders = orders.limit(10) unless params[:orders] == "all"
      orders = orders.to_a
      show_all.("orders", orders.size, order_count, "orders")
      table_for orders, class: "ap-orders" do
        column "Menu" do |order|
          div auto_link(order.menu)
          a "##{order.id}", href: admin_order_path(order), class: "ap-ref", title: "Order ##{order.id}"
        end
        column :items do |order|
          render partial: "admin/orders/order", locals: { order: order }
        end
        column :paid do |order|
          if order.stripe_charge_amount.present?
            a number_to_currency(order.stripe_charge_amount), href: "https://dashboard.stripe.com/payments/#{order.stripe_charge_id}", target: "_blank", title: "via Stripe"
            if order.stripe_receipt_url.present?
              text_node " "
              a "Receipt", href: order.stripe_receipt_url, target: "_blank", title: "Stripe Receipt"
            end
            div "+ #{helpers.pluralize(order.credits_used, 'credit')}", title: "Credits applied" if order.mixed_payment?
            div "+ #{number_to_currency(order.comp_amount)} comp", title: "Comp link" if order.comp_link?
          else
            span pluralize(order.credits, "credit")
          end
        end
        column(:comments, &:comments_html)
      end
    end

    panel "Credits", id: "credit-history" do
      h4 "Available credits: #{balance}"
      # ReminderMailer#credit_balance_email: their balance, a link to their
      # menu, and how to buy more when they're low or out.
      div class: "ap-credit-reminder", "data-whats-new": "credit-reminder" do
        reminder_name = user.first_name.presence || user.name
        text_node button_to("Email #{reminder_name} a credit reminder", credit_reminder_admin_user_path(user),
                            class: "ap-btn",
                            data: { confirm: "Email #{reminder_name} their credit balance (#{balance})?" })
      end
      ledger = user.credit_ledger.reverse
      shown = params[:ledger] == "all" ? ledger : ledger.first(20)
      show_all.("ledger", shown.size, ledger.size, "entries")
      table_for shown, class: "index_table credit-ledger" do
        column :when do |entry|
          entry.at.strftime("%a %-m/%-d/%y %-l:%M%P")
        end
        column :change do |entry|
          entry.change.positive? ? "+#{entry.change}" : entry.change.to_s
        end
        column :balance
        column :details do |entry|
          case entry.source
          when CreditItem
            text_node entry.source.memo.presence || (entry.change.negative? ? "Credits removed" : "Credits added")
          when Order
            text_node auto_link(entry.source, "Order ##{entry.source.id}")
            text_node " · "
            text_node auto_link(entry.source.menu)
            text_node " · #{entry.source.item_list}"
            text_node " · rest paid by card (#{number_to_currency(entry.source.stripe_charge_amount)})" if entry.source.mixed_payment?
          end
        end
        column :by do |entry|
          if entry.by.nil?
            span(entry.source.try(:stripe_charge_id).present? ? "Stripe" : "—", class: "empty")
          elsif entry.by == user
            text_node "Customer"
          else
            auto_link(entry.by, entry.by.first_name.presence || entry.by.name)
          end
        end
      end
    end

    # History nobody needs on the way to adding a credit: folded shut, one tap
    # to open (still rendered with the page).
    email_count = user.messages.count
    details class: "ap-fold ap-fold-single", id: "emails-fold" do
      summary "Emails (#{email_count})"
      panel "Emails", id: "emails" do
        emails = user.messages.includes(:menu).order(sent_at: :desc)
        emails = emails.limit(10) unless params[:emails] == "all"
        emails = emails.to_a
        show_all.("emails", emails.size, email_count, "emails")
        short = ->(t) { t&.strftime("%-m/%-d/%y %-l:%M%P") }
        table_for emails, class: "ap-emails" do
          column(:sent_at) { |email| short.(email.sent_at) }
          column :subject
          column("Type") { |email| mailer_label(email.mailer) }
          column("Menu") { |email| auto_link email.menu }
          column("Opened") { |email| short.(email.opened_at) }
          column("Clicked") { |email| short.(email.clicked_at) }
        end
      end
    end

    if EmailArchive.available? && user.created_at < EmailArchive.cutoff
      details class: "ap-fold ap-fold-single", id: "archived-emails-fold" do
        summary "Archived emails (sent before #{EmailArchive.cutoff.strftime('%b %Y')})"
        panel "Archived emails (sent before #{EmailArchive.cutoff.strftime('%b %Y')})" do
          rows = EmailArchive.load_for_admin(user_id: user.id) { |archive| archive.for_user(user) }
          render partial: "admin/email_archive/rows", locals: { rows: rows }
        end
      end
    end

    version_count = user.versions.count
    details class: "ap-fold ap-fold-single", id: "versions-fold" do
      summary "Version history (#{version_count})"
      panel "Version History", id: "versions" do
        versions = user.versions.order(created_at: :desc)
        versions = versions.limit(10) unless params[:versions] == "all"
        versions = versions.to_a
        admins = User.unscoped.where(id: versions.filter_map { |v| v.whodunnit.presence }.uniq).index_by { |u| u.id.to_s }
        show_all.("versions", versions.size, version_count, "changes")
        table_for versions do
          column :created_at
          column :event
          column :whodunnit do |v|
            if v.whodunnit.present?
              admin = admins[v.whodunnit]
              admin ? auto_link(admin, admin.name) : v.whodunnit
            end
          end
          column :changes do |v|
            if v.changeset.present?
              v.changeset.except("updated_at", "encrypted_password").map do |attr, (old_val, new_val)|
                "#{attr}: #{old_val.inspect} → #{new_val.inspect}"
              end.join(", ")
            end
          end
        end
      end
    end

    active_admin_comments

    panel "Danger zone", id: "danger-zone", class: "ap-danger-zone" do
      if order_count.zero?
        para "This member has no orders, so the account can be deleted. This can't be undone.", class: "ap-note"
        text_node link_to("Delete member", admin_user_path(user), method: :delete, class: "ap-btn ap-btn-danger",
                          data: { confirm: "Delete #{user.name}? This can't be undone." })
      else
        para "Members with orders can't be deleted.", class: "ap-note"
      end
    end
  end

  member_action :resend_menu, method: :post do
    user = resource
    menu = Menu.current
    MenuMailer.with(menu: menu, user: user).weekly_menu_email.deliver_now

    notice = "Menu '#{menu.name}' was emailed to #{user.name}"
    ActiveAdmin::Comment.create(body: notice,
                                namespace: "admin",
                                resource: menu,
                                author: current_admin_user)

    redirect_to collection_path, notice: notice
  end

  # The "Email … a credit reminder" button in the Credits panel. The email
  # shows up under the member's Emails (ahoy_messages); the comment says who
  # sent it.
  member_action :credit_reminder, method: :post do
    user = resource
    ReminderMailer.with(user: user).credit_balance_email.deliver_later

    notice = "Emailed #{user.name} a credit reminder (balance: #{user.credits})"
    ActiveAdmin::Comment.create(body: notice, namespace: "admin", resource: user, author: current_admin_user)

    redirect_to admin_user_path(user), notice: notice
  end


  controller do
    helper_method :admin_index_top_partial

    # Quick search (?search=meg): when exactly one member matches, go straight
    # to their page. Search then member is the main trip through this index.
    # Sidebar filters and scopes never redirect.
    def index
      if (id = single_search_hit)
        return redirect_to admin_user_path(id)
      end

      super
    end

    def scoped_collection
      scope = super
      params[:search].present? ? UserSearch.relation(params[:search], scope: scope) : scope
    end

    # only update a user's password if a new password is specified
    def update
      if params[:user][:password].blank?
        params[:user].delete("password")
      end
      super
    end

    # modify the destroy action to disallow deleting users who have orders
    def destroy
      unless resource.orders.empty?
        return redirect_to collection_path, alert: "Only users without orders can be deleted"
      end

      resource.destroy!
      redirect_to collection_path, notice: "User '#{resource.name}' deleted"
    end

    private

    # The partial AdminPagesIndexTop (config/initializers/admin_pages_head.rb)
    # renders above the index table.
    def admin_index_top_partial
      "admin/users/quick_search" if action_name == "index"
    end

    def single_search_hit
      return unless params[:search].present? && request.format.html?
      return if params[:q].present? || params[:scope].present?

      ids = UserSearch.relation(params[:search], scope: User.unscoped).limit(2).pluck(:id)
      ids.first if ids.size == 1
    end
  end
end
