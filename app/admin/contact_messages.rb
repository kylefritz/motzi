ActiveAdmin.register ContactMessage do
  menu parent: "Advanced", label: "Contact Messages", priority: 50

  actions :index, :show, :destroy

  config.filters = false
  config.sort_order = "created_at_desc"

  # Spam is kept, never dropped: the contact form flags bots and sales pitches
  # (ContactController, ContactMessageTriageJob) and they wait here, unemailed.
  scope("Inbox", default: true, &:inbox)
  scope("Spam", &:spam)
  scope :all

  index do
    selectable_column
    column :created_at, sortable: :created_at do |msg|
      msg.created_at.in_time_zone.strftime("%-m/%-d %l:%M%P")
    end
    column :name
    column :email
    column :phone
    column :message do |msg|
      truncate(msg.message, length: 80)
    end
    column("Spam check") do |msg|
      span(msg.spam_label, "data-whats-new": "contact-spam") if msg.spam?
    end
    actions
  end

  show do
    attributes_table do
      row :id
      row :created_at
      row :name
      row :email do |msg|
        link_to(msg.email, "mailto:#{msg.email}") if msg.email.present?
      end
      row :phone
      row :message
      row("Spam check") do |msg|
        if msg.spam?
          span(msg.spam_label, "data-whats-new": "contact-spam")
        elsif msg.spam_score
          "Looks fine (#{(msg.spam_score * 100).round}% sales pitch)"
        end
      end
      row("Emailed to the bakery") { |msg| msg.notified_at&.in_time_zone&.strftime("%b %-d, %-l:%M%P") || "No" }
      row :ip
      row :user_agent
    end
  end

  action_item :not_spam, only: :show, if: proc { resource.spam? } do
    link_to "Not spam: email it to us", not_spam_admin_contact_message_path(resource),
            method: :post, class: "ap-action-primary"
  end

  action_item :mark_spam, only: :show, if: proc { !resource.spam? } do
    link_to "Mark as spam", mark_spam_admin_contact_message_path(resource), method: :post
  end

  member_action :not_spam, method: :post do
    resource.update!(spam: false)
    resource.notify_bakery!
    redirect_to resource_path, notice: "Moved to the inbox and emailed to the bakery."
  end

  member_action :mark_spam, method: :post do
    resource.mark_spam!(:staff)
    redirect_to collection_path, notice: "Marked as spam."
  end
end
