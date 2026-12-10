require "test_helper"
require "moved_to_redirect"

class MovedToRedirectTest < ActiveSupport::TestCase
  def call(method: "GET", path: "/", query: nil)
    app = ->(_env) { flunk "a moved deployment must not serve requests itself" }
    env = Rack::MockRequest.env_for("https://motzibread.herokuapp.com#{path}#{query ? "?#{query}" : ""}", method: method)
    MovedToRedirect.new(app, "motzibread.com").call(env)
  end

  test "301s page loads to the new host, preserving path and query" do
    status, headers, = call(path: "/menu", query: "uid=abc")
    assert_equal 301, status
    assert_equal "https://motzibread.com/menu?uid=abc", headers["Location"]
    assert_equal "no-store", headers["Cache-Control"]
  end

  test "308s writes so the method and body are kept" do
    %w[POST PUT PATCH DELETE].each do |method|
      status, headers, = call(method: method, path: "/orders")
      assert_equal 308, status, method
      assert_equal "https://motzibread.com/orders", headers["Location"]
    end
  end

  test "nothing is exempt: webhooks and health checks redirect too" do
    { "/stripe/webhooks" => "POST", "/reply_ingress" => "POST", "/health/admin" => "GET", "/up" => "GET" }.each do |path, method|
      status, = call(method: method, path: path)
      assert_includes [ 301, 308 ], status, path
    end
  end
end
