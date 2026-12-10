# Use Cloudflare's CF-Connecting-IP as the visitor's address (CloudflareClientIp).
# It goes first in the stack so ActionDispatch::RemoteIp, rack-attack, Ahoy and
# error tracking all see the real visitor.
require "cloudflare_client_ip"

Rails.application.config.middleware.insert_before 0, CloudflareClientIp
