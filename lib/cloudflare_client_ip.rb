require "ipaddr"

# motzibread.com is proxied through Cloudflare, and Railway's edge sits behind
# that, so the app sees Railway's edge address (CDN77, 152.233.x.x) as the
# client. Every visitor then shares a handful of IPs: rack-attack's per-IP form
# limits throttle them together, and Ahoy visits and error events record the
# proxy instead of the visitor.
#
# Cloudflare sends the visitor's address in CF-Connecting-IP. This middleware
# makes that the request's address (REMOTE_ADDR) and drops the forwarded-for
# chain, so request.remote_ip (Rails) and request.ip (Rack, which rack-attack
# throttles on) both return it.
#
# Someone who calls the Railway hostname directly can set the header to any
# value. The cost is small: the only per-IP decisions are spam throttles, which
# the honeypot and Turnstile back up. Values that aren't IP addresses are
# ignored.
class CloudflareClientIp
  HEADER = "HTTP_CF_CONNECTING_IP".freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    if (ip = client_ip(env))
      env["REMOTE_ADDR"] = ip
      env.delete("HTTP_X_FORWARDED_FOR")
      env.delete("HTTP_FORWARDED")
    end
    @app.call(env)
  end

  private

  def client_ip(env)
    value = env[HEADER].to_s.strip
    return if value.empty?

    IPAddr.new(value).to_s
  rescue IPAddr::Error
    nil
  end
end
