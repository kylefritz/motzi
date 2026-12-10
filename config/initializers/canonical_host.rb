# Host redirects, both no-ops while their env var is unset.
#
# CANONICAL_HOST=motzibread.com: a live deployment reached by another name
# (e.g. its *.up.railway.app host) 301s to the custom domain. Health checks
# and webhooks are exempt (CanonicalHostRedirect).
#
# MOVED_TO=motzibread.com: a retired deployment (Heroku after the Railway
# cutover) redirects every request, writes included, and serves nothing
# itself (MovedToRedirect). It runs first, so no other middleware, database
# or session work happens. Takes precedence over CANONICAL_HOST.
if ENV["MOVED_TO"].present?
  require "moved_to_redirect"

  Rails.application.config.middleware.insert_before 0, MovedToRedirect, ENV["MOVED_TO"]
elsif ENV["CANONICAL_HOST"].present?
  require "canonical_host_redirect"

  Rails.application.config.middleware.insert_before Rack::Runtime,
                                                    CanonicalHostRedirect,
                                                    ENV["CANONICAL_HOST"]
end
