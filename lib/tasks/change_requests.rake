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
      puts "##{r.id} [#{r.status}] #{r.created_at.to_date} #{r.user.first_name} on #{r.page}#{" (#{marks})" if marks.present?}: #{r.body.truncate(100)}"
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
      status: r.status, reply: r.reply, picture: picture
    )
  end

  desc "Reply to a request: change_requests:reply[ID,STATUS,BASE64 TEXT] (bin/change-requests reply does the encoding)"
  task :reply, [ :id, :status, :text64 ] => :environment do |_t, args|
    text = Base64.urlsafe_decode64(args[:text64].to_s).force_encoding("UTF-8")
    abort "The reply is empty." if text.strip.empty?
    abort "Status is one of: #{ChangeRequest::STATUSES.join(', ')}" unless ChangeRequest::STATUSES.include?(args[:status])

    r = ChangeRequest.find(args[:id])
    r.reply!(text, status: args[:status])
    puts "Replied to ##{r.id} (#{r.status}). #{r.user.first_name} sees it under the request on #{r.page}."
  end
end
