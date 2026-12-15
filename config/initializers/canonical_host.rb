# CANONICAL_HOST=motzibread.com: a live deployment reached by another name
# (e.g. its *.up.railway.app host) 301s to the custom domain. Health checks
# and webhooks are exempt (CanonicalHostRedirect). A no-op while unset.
#
# Old motzibread.herokuapp.com links are redirected by a separate tiny app on
# Heroku (heroku-redirect/), not by Rails.
if ENV["CANONICAL_HOST"].present?
  require "canonical_host_redirect"

  Rails.application.config.middleware.insert_before Rack::Runtime,
                                                    CanonicalHostRedirect,
                                                    ENV["CANONICAL_HOST"]
end
