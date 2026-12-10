require "test_helper"

class ShopConfigTest < ActiveSupport::TestCase
  test "has config for motzi" do
    motzi = ShopConfig.load_config_for_shop_id!("motzi")

    refute motzi.empty?, "should have keys"
  end

  test "has important keys" do
    refute_nil ShopConfig.shop.id
    refute_nil ShopConfig.shop.name
    refute_nil ShopConfig.shop.short_name
    refute_nil ShopConfig.shop.marketing_domain
    refute_nil ShopConfig.shop.app_domain
    refute_nil ShopConfig.shop.email_reply_to
    refute_nil ShopConfig.shop.pay_it_forward
    refute_nil ShopConfig.shop.pay_what_you_can
  end

  test "non-existant shop" do
    error = assert_raises(RuntimeError) { ShopConfig.load_config_for_shop_id!("shoppy") }
    assert_equal "No shop settings for shoppy", error.message
  end

  test "no config for retired shops" do
    assert_raise do
      ShopConfig.load_config_for_shop_id!("jinji")
    end

    assert_raise do
      ShopConfig.load_config_for_shop_id!("dutch_courage")
    end
  end

  test "app_domain prefers CANONICAL_HOST" do
    env = { "CANONICAL_HOST" => "motzibread.com", "RAILWAY_PUBLIC_DOMAIN" => "motzi-production.up.railway.app" }
    assert_equal "motzibread.com", ShopConfig.app_domain(env)
  end

  test "app_domain uses Railway's public domain until CANONICAL_HOST is set" do
    env = { "RAILWAY_PUBLIC_DOMAIN" => "motzi-production.up.railway.app" }
    assert_equal "motzi-production.up.railway.app", ShopConfig.app_domain(env)
    assert_equal "motzi-production.up.railway.app", ShopConfig.app_domain(env.merge("CANONICAL_HOST" => ""))
  end

  test "app_domain ignores the old Heroku variables" do
    env = { "HEROKU_APP_DEFAULT_DOMAIN_NAME" => "motzi-pr-9-28d850dcb0dd.herokuapp.com",
            "HEROKU_APP_NAME" => "motzi-pr-9" }
    assert_equal "motzibread.com", ShopConfig.app_domain(env)
  end

  test "app_domain falls back to shop.yml, the public domain" do
    assert_equal "motzibread.com", ShopConfig.shop.app_domain
    assert_equal ShopConfig.shop.app_domain, ShopConfig.app_domain({})
    assert_equal ShopConfig.shop.app_domain, ShopConfig.app_domain("CANONICAL_HOST" => "", "RAILWAY_PUBLIC_DOMAIN" => "")
  end
end
