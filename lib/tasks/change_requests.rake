# Requests for Kyle (#544, ChangeRequest), for a coding agent. Use
# bin/change-requests, which runs these in production over `railway ssh`
# (or locally with --local) and fetches the picture.
namespace :change_requests do
  desc "Open requests, one line each (ALL=1 for every request)"
  task list: :environment do
    requests = ENV["ALL"] ? ChangeRequest.newest : ChangeRequest.pending.newest
    puts "No open requests." if requests.none?
    requests.includes(:user).limit(200).each do |r|
      marks = [ ("#{r.pins.size} pins" if r.pins.any?), ("pen" if r.strokes.positive?) ].compact.join(", ")
      puts "##{r.id} [#{r.status}] #{r.created_at.to_date} #{r.user.first_name} on #{r.page}#{" (#{marks})" if marks.present?}: " \
           "#{r.body.truncate(100)}#{" -> #{r.resolved_by_url}" if r.resolved_by_url.present?}"
    end
  end

  desc "One request in full, as JSON, with a link to its picture that works for an hour"
  task :show, [ :id ] => :environment do |_t, args|
    r = ChangeRequest.find(args[:id])
    picture =
      if r.picture.attached?
        r.picture.service.respond_to?(:path_for) ? r.picture.service.path_for(r.picture.key) : r.picture.url(expires_in: 1.hour)
      end
    puts JSON.pretty_generate(
      id: r.id, created: r.created_at.iso8601, from: r.user.first_name, role: r.user.is_admin? ? "admin" : "pizza chef",
      page: r.page, link: r.link, view: r.view, viewport: r.viewport, body: r.body, pins: r.pins, strokes: r.strokes,
      status: r.status, reply: r.reply, resolved_by: r.resolved_by_url, picture: picture
    )
  end

  desc "Reply to a request: change_requests:reply[ID,STATUS,BASE64 TEXT,pr|issue,NUMBER OR BASE64 LINK] " \
       "(bin/change-requests reply does the encoding). Done needs the PR or issue that resolved it."
  task :reply, [ :id, :status, :text64, :kind, :ref ] => :environment do |_t, args|
    # the text is decoded as UTF-8 and scrubbed: a container without a UTF-8
    # locale must never store a binary string
    text = MarketingCopy.utf8(Base64.urlsafe_decode64(args[:text64].to_s))
    abort "The reply is empty." if text.strip.empty?
    abort "Status is one of: #{ChangeRequest::STATUSES.join(', ')}" unless ChangeRequest::STATUSES.include?(args[:status])

    link = nil
    if args[:ref].present?
      ref = args[:ref].match?(/\A#?\d+\z/) ? args[:ref] : MarketingCopy.utf8(Base64.urlsafe_decode64(args[:ref]))
      link = ChangeRequest.github_url(args[:kind] == "issue" ? :issue : :pr, ref)
      abort "That isn't a GitHub pull request or issue: #{ref}" unless link
    end

    r = ChangeRequest.find(args[:id])
    begin
      r.reply!(text, status: args[:status], resolved_by: link, require_link: true)
    rescue ActiveRecord::RecordInvalid => e
      abort e.record.errors.full_messages.to_sentence
    end
    puts "Replied to ##{r.id} (#{r.status}#{", #{r.resolved_by_url}" if r.resolved_by_url.present?}). " \
         "#{r.user.first_name} sees it under the request on #{r.page}."
  end
end
