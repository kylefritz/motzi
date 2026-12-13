# Block scanner / bot traffic at the rack layer so it never reaches Rails
# routing and never shows up in the logs as RoutingError noise.
class Rack::Attack
  # Motzi has no legitimate .php / .zip / .sql / .bak endpoints and no WordPress
  # or Laravel install, so these are all scanner probes.
  SCANNER_PATHS = %r{
    \.php(\?|/|$)                              # PHP probes
    | /wp[-_](admin|content|login|includes)    # WordPress paths
    | /(laravel|telescope)                     # Laravel paths
    | \.(zip|tar|tar\.gz|tgz|rar|7z|sql|bak|backup)$  # backup archive probes
    | /\.env
    | /\.git
    | /xmlrpc
    | /sitemap\.txt                            # we only serve /sitemap.xml
  }x

  blocklist("scanner paths") do |req|
    SCANNER_PATHS.match?(req.path)
  end

  # Rails routes "/contact", "/contact/", "/contact.json" and so on to the same
  # action, so the throttles below match the path with any format suffix or
  # trailing slash.
  def self.path_matches?(req, path)
    req.path.match?(%r{\A#{Regexp.escape(path)}(\.\w+)?/?\z})
  end

  # Limit contact form submissions to 5 per hour per IP. The form is public, so
  # this is the main spam mitigation alongside the view-layer honeypot field.
  throttle("contact form per ip", limit: 5, period: 1.hour) do |req|
    req.ip if req.post? && path_matches?(req, "/contact")
  end

  # Feedback forms (error pages, the menu's "Share feedback") email the bakery
  # and some skip Turnstile, so they get the same limit.
  throttle("feedback per ip", limit: 5, period: 1.hour) do |req|
    req.ip if req.post? && path_matches?(req, "/api/feedbacks")
  end

  # Claiming a comp link (and "Email me my link again") creates accounts and
  # sends mail from a public page.
  throttle("comp link posts per ip", limit: 10, period: 1.hour) do |req|
    req.ip if req.post? && req.path.start_with?("/comp/")
  end
end

Rack::Attack.blocklisted_responder = ->(_req) { [ 404, { "Content-Type" => "text/plain" }, [ "Not Found" ] ] }
Rack::Attack.throttled_responder = ->(_req) { [ 429, { "Content-Type" => "text/plain" }, [ "Too Many Requests" ] ] }
