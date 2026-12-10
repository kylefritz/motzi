# Requests for Kyle (#544): what admins and pizza chefs sent with the "Ask
# Kyle" button. Kyle (or a coding agent, with bin/change-requests) replies
# here; the reply shows under the request on the page it came from.
ActiveAdmin.register ChangeRequest do
  menu parent: "Advanced", label: "Requests for Kyle", priority: 51

  actions :index, :show, :destroy
  config.filters = false
  config.sort_order = "created_at_desc"
  includes :user

  scope :all
  scope("Open", default: true) { |requests| requests.pending }

  index title: "Requests for Kyle" do
    column("Sent", sortable: :created_at) { |r| r.created_at.in_time_zone.strftime("%-m/%-d %l:%M%P") }
    column("From") { |r| r.user.first_name.presence || r.user.email }
    column :page
    column("Request") { |r| truncate(r.body.presence || "(drawing only)", length: 90) }
    column :status
    column("Reply") { |r| truncate(r.reply.to_s, length: 60) }
    column("Resolved by") { |r| link_to(r.resolved_by_label, r.resolved_by_url, target: "_blank", rel: "noopener") if r.resolved_by_url.present? }
    actions
  end

  show title: proc { |r| "Request ##{r.id}" } do
    attributes_table do
      row("Sent") { |r| r.created_at.in_time_zone.strftime("%b %-d, %Y %-l:%M%P") }
      row("From") { |r| link_to(r.user.name, admin_user_path(r.user)) }
      row("Page") { |r| r.link.present? ? link_to(r.page, r.link) : r.page }
      row("Request") { |r| simple_format(r.body.presence || "(drawing only)") }
      row("Pointed at") do |r|
        if r.pins.any?
          ul do
            r.pins.each { |pin| li "#{pin['n']}: #{pin['label'] || 'a spot'} (#{pin['id']})" }
          end
        end
      end
      row("Screen") { |r| r.viewport }
      row("Picture") do |r|
        if r.picture.attached?
          img src: picture_change_request_path(r), alt: "What they marked", style: "max-width: 100%; border: 1px solid #E9DCC6;"
          para "The marks are on white: open the page at this screen size to see what's under them.", class: "ms-hint"
        end
      end
      row :status
      row("Reply") { |r| simple_format(r.reply.to_s) }
      row("Resolved by") { |r| link_to(r.resolved_by_label, r.resolved_by_url, target: "_blank", rel: "noopener") if r.resolved_by_url.present? }
      row("Replied") { |r| r.replied_at&.in_time_zone&.strftime("%b %-d, %Y %-l:%M%P") }
    end

    panel "Reply" do
      form action: reply_admin_change_request_path(resource), method: :post, class: "cr-reply" do
        input type: :hidden, name: :authenticity_token, value: form_authenticity_token
        textarea resource.reply, name: :reply, rows: 4, required: true, style: "width: 100%; box-sizing: border-box;",
                                 placeholder: "What changed, and where (PR link). They'll see this under their request."
        input type: :text, name: :resolved_by, value: resource.resolved_by_url, style: "width: 100%; box-sizing: border-box; margin: 8px 0;",
              placeholder: "The PR or issue that resolved it: 545, or a GitHub link"
        select name: :status do
          [ [ "Done", "done" ], [ "Not doing", "wontfix" ], [ "Asking a question (stays open)", "open" ] ].each do |label, value|
            # Done unless it was already answered another way
            option label, value: value, selected: ((resource.open? ? "done" : resource.status) == value || nil)
          end
        end
        input type: :submit, value: "Send reply", class: "am-btn"
      end
    end
  end

  member_action :reply, method: :post do
    status = ChangeRequest::STATUSES.include?(params[:status]) ? params[:status] : "done"
    given = params[:resolved_by].to_s.strip
    link = ChangeRequest.github_url(:pr, given)
    if given.present? && link.nil?
      return redirect_to admin_change_request_path(resource), alert: "That isn't a GitHub pull request or issue link. Nothing was sent."
    end
    resource.reply!(params[:reply], status: status, resolved_by: link)
    redirect_to admin_change_request_path(resource), notice: "Replied. They'll see it under their request."
  end
end
