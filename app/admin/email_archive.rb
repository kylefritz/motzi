# Search the email log older than 12 months (EmailArchive: Parquet in S3,
# loaded on demand). Newer emails are under Advanced → Emails.
ActiveAdmin.register_page "Email Archive" do
  menu parent: "Advanced", label: "Email archive", priority: 3

  content title: "Email archive" do
    unless EmailArchive.available?
      para "The email archive needs DuckDB, which isn't installed on this server."
      next
    end

    archive = EmailArchive.new
    years = EmailArchive.load_for_admin(page: "email_archive") { archive.archived_years }
    if years.nil?
      para "Couldn't reach the email archive right now. The error is in Error Events."
      next
    end
    filters = params.permit(:to, :subject, :user_id, :menu_id, :year).to_h.compact_blank.symbolize_keys

    para "Emails sent before #{EmailArchive.cutoff.strftime('%B %Y')} live here (#{years.join(', ').presence || 'nothing archived yet'}). " \
         "Newer ones are under Advanced → Emails."

    form action: admin_email_archive_path, method: :get, class: "email-archive-search", "data-whats-new": "email-archive" do
      label "To contains "
      input type: "text", name: "to", value: params[:to]
      label " Subject contains "
      input type: "text", name: "subject", value: params[:subject]
      label " User id "
      input type: "text", name: "user_id", value: params[:user_id], size: 6
      label " Menu id "
      input type: "text", name: "menu_id", value: params[:menu_id], size: 6
      label " Year "
      select name: "year" do
        option "Any", value: ""
        years.reverse_each do |year|
          option year, value: year, selected: params[:year].to_s == year.to_s
        end
      end
      input type: "submit", value: "Search"
    end

    if filters.any?
      limit = 500
      rows = begin
        archive.search(**filters, limit: limit)
      rescue StandardError => e
        Rails.error.report(e, handled: true, severity: :warning, context: { page: "email_archive", filters: filters })
        nil
      end
      panel "Results" do
        render partial: "admin/email_archive/rows", locals: { rows: rows, limit: limit }
      end
    end
  end
end
