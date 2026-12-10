require "test_helper"
require "cloudflare_client_ip"

class CloudflareClientIpTest < ActiveSupport::TestCase
  # Records the env the app below the middleware receives.
  def call(env)
    seen = nil
    app = ->(e) { seen = e.dup; [ 200, {}, [] ] }
    CloudflareClientIp.new(app).call(Rack::MockRequest.env_for("/", env))
    seen
  end

  def ips(env)
    [ ActionDispatch::Request.new(env).remote_ip, Rack::Request.new(env).ip ]
  end

  test "uses CF-Connecting-IP as the client address for Rails and Rack" do
    env = call("REMOTE_ADDR" => "10.0.0.5",
               "HTTP_X_FORWARDED_FOR" => "173.59.235.50, 152.233.47.68",
               "HTTP_CF_CONNECTING_IP" => "173.59.235.50")

    assert_equal [ "173.59.235.50", "173.59.235.50" ], ips(env)
    assert_nil env["HTTP_X_FORWARDED_FOR"]
  end

  test "accepts IPv6 visitors" do
    env = call("REMOTE_ADDR" => "10.0.0.5", "HTTP_CF_CONNECTING_IP" => "2001:db8::1")

    assert_equal [ "2001:db8::1", "2001:db8::1" ], ips(env)
  end

  test "leaves requests without the header alone" do
    env = call("REMOTE_ADDR" => "10.0.0.5", "HTTP_X_FORWARDED_FOR" => "198.51.100.9")

    assert_equal "198.51.100.9", env["HTTP_X_FORWARDED_FOR"]
    assert_equal "10.0.0.5", env["REMOTE_ADDR"]
  end

  test "ignores a header that isn't an IP address" do
    env = call("REMOTE_ADDR" => "10.0.0.5", "HTTP_CF_CONNECTING_IP" => "<script>")

    assert_equal "10.0.0.5", env["REMOTE_ADDR"]
  end

  test "is installed ahead of rack-attack" do
    stack = Rails.application.middleware.map(&:klass)

    assert_operator stack.index(CloudflareClientIp), :<, stack.index(Rack::Attack)
  end
end
