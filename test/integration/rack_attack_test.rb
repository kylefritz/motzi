require "test_helper"

class RackAttackTest < ActionDispatch::IntegrationTest
  setup do
    Rack::Attack.enabled = true
    # POST /contact is gated until the marketing site is live; the throttle
    # test needs real submissions to reach the controller.
    Setting.homepage = "marketing"
  end

  teardown do
    Setting.homepage = "menu"
  end

  [
    "/wp-content/index.php",
    "/222.php",
    "/about.php",
    "/wp-admin/setup-config.php",
    "/wp-login.php",
    "/wp_admin/install.php",
    "/laravel-filemanager/",
    "/telescope",
    "/.env",
    "/.git/config",
    "/xmlrpc.php",
    "/sitemap.txt",
    "/config.zip",
    "/wp-backup.zip",
    "/wordpress_backup.zip",
    "/db.sql",
    "/site.bak",
    "/archive.tar.gz",
    "/files.tgz",
    "/data.rar",
    "/dump.7z",
    "/backup.backup"
  ].each do |path|
    test "blocks scanner path #{path}" do
      get path
      assert_response :not_found
      assert_equal "Not Found", response.body
    end
  end

  test "does not block legitimate routes" do
    get "/"
    assert_not_equal 404, response.status, "root should not be blocked"
    refute_equal "Not Found", response.body
  end

  test "does not block the sitemap" do
    get "/sitemap.xml"
    assert_response :success
  end

  test "throttles excessive POST /contact submissions per IP" do
    # The test env uses NullStore, so we swap in a real MemoryStore for throttle
    # counting, then restore the original store afterwards.
    original_store = Rack::Attack.cache.store
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new

    valid_params = { contact_message: { name: "X", email: "x@y.com", message: "hi" } }

    # First 5 requests are not throttled (200/302/422 all fine — just not 429).
    5.times do
      post "/contact", params: valid_params, env: { "REMOTE_ADDR" => "1.2.3.4" }
      refute_equal 429, response.status, "should not be throttled within limit"
    end

    # 6th request hits the throttle.
    post "/contact", params: valid_params, env: { "REMOTE_ADDR" => "1.2.3.4" }
    assert_response :too_many_requests
  ensure
    Rack::Attack.cache.store = original_store
  end

  test "GET /contact is not throttled" do
    original_store = Rack::Attack.cache.store
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new

    10.times { get "/contact", env: { "REMOTE_ADDR" => "5.6.7.8" } }
    assert_response :success
  ensure
    Rack::Attack.cache.store = original_store
  end

  test "the contact throttle can't be dodged with a format suffix or trailing slash" do
    with_throttle_store do
      valid_params = { contact_message: { name: "X", email: "x@y.com", message: "hi" } }

      assert_difference -> { ContactMessage.count }, 5 do
        [ "/contact.json", "/contact/", "/contact.json", "/contact", "/contact.html", "/contact.json", "/contact/" ].each do |path|
          post path, params: valid_params, env: { "REMOTE_ADDR" => "1.2.3.5" }
        end
      end
      assert_response :too_many_requests
    end
  end

  test "throttles excessive POST /api/feedbacks submissions per IP" do
    with_throttle_store do
      params = { feedback: { source: "500", message: "Everything broke" } }

      assert_difference -> { Feedback.count }, 5 do
        5.times do
          post "/api/feedbacks", params: params, as: :json, env: { "REMOTE_ADDR" => "1.2.3.6" }
          assert_response :created
        end
        post "/api/feedbacks", params: params, as: :json, env: { "REMOTE_ADDR" => "1.2.3.6" }
        assert_response :too_many_requests
        post "/api/feedbacks.json", params: params, as: :json, env: { "REMOTE_ADDR" => "1.2.3.6" }
        assert_response :too_many_requests
      end

      # another visitor is unaffected
      post "/api/feedbacks", params: params, as: :json, env: { "REMOTE_ADDR" => "1.2.3.7" }
      assert_response :created
    end
  end

  test "throttles sign-in attempts per IP" do
    with_throttle_store do
      params = { user: { email: "nobody@example.com", password: "wrong" } }
      10.times do
        post "/users/sign_in", params: params, env: { "REMOTE_ADDR" => "2.2.2.1" }
        refute_equal 429, response.status
      end
      post "/users/sign_in", params: params, env: { "REMOTE_ADDR" => "2.2.2.1" }
      assert_response :too_many_requests

      post "/users/sign_in", params: params, env: { "REMOTE_ADDR" => "2.2.2.2" }
      refute_equal 429, response.status, "another visitor is unaffected"
    end
  end

  test "throttles sign-in attempts per email across IPs" do
    with_throttle_store do
      20.times do |i|
        post "/users/sign_in", params: { user: { email: "Target@Example.com ", password: "x" } }, env: { "REMOTE_ADDR" => "2.3.0.#{i}" }
        refute_equal 429, response.status
      end
      post "/users/sign_in", params: { user: { email: "target@example.com", password: "x" } }, env: { "REMOTE_ADDR" => "2.3.1.1" }
      assert_response :too_many_requests

      post "/users/sign_in", params: { user: { email: "someone.else@example.com", password: "x" } }, env: { "REMOTE_ADDR" => "2.3.1.2" }
      refute_equal 429, response.status
    end
  end

  test "throttles password reset requests per IP" do
    with_throttle_store do
      5.times do
        post "/users/password", params: { user: { email: "x@example.com" } }, env: { "REMOTE_ADDR" => "2.4.0.1" }
        refute_equal 429, response.status
      end
      post "/users/password", params: { user: { email: "x@example.com" } }, env: { "REMOTE_ADDR" => "2.4.0.1" }
      assert_response :too_many_requests
    end
  end

  test "throttles sign-ups per IP" do
    with_throttle_store do
      10.times do |i|
        post "/users", params: { user: { email: "new#{i}@example.com" } }, env: { "REMOTE_ADDR" => "2.5.0.1" }
        refute_equal 429, response.status
      end
      post "/users", params: { user: { email: "new@example.com" } }, env: { "REMOTE_ADDR" => "2.5.0.1" }
      assert_response :too_many_requests
    end
  end

  test "throttles guest orders (with an email) per IP, JSON or form; members aren't counted" do
    with_throttle_store do
      10.times do |i|
        post "/orders.json", params: { email: "guest#{i}@example.com", cart: [] }, as: :json, env: { "REMOTE_ADDR" => "2.6.0.1" }
        refute_equal 429, response.status
      end
      post "/orders.json", params: { email: "guest@example.com", cart: [] }, as: :json, env: { "REMOTE_ADDR" => "2.6.0.1" }
      assert_response :too_many_requests
      post "/orders", params: { email: "guest@example.com" }, env: { "REMOTE_ADDR" => "2.6.0.1" }
      assert_response :too_many_requests

      # an order without an email (a signed-in member or a ?uid= link) isn't a guest checkout
      post "/orders.json", params: { uid: users(:ljf).hashid, cart: [] }, as: :json, env: { "REMOTE_ADDR" => "2.6.0.1" }
      refute_equal 429, response.status
    end
  end

  private

  # The test env uses NullStore, so swap in a real MemoryStore for counting.
  def with_throttle_store
    original_store = Rack::Attack.cache.store
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rack::Attack.cache.store = original_store
  end
end
