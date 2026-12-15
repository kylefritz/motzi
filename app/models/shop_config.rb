# The bakery's fixed settings from config/shop.yml (name, domains, reply-to
# address, pay-what-you-can). Read once per process: ~50 call sites read it,
# several per request.
class ShopConfig
  def self.shop
    @shop ||= begin
      shop_hash = Rails.application.config_for(:shop, env: "motzi")
      # config_for returns nil (not {}) when shop.yml has no motzi entry
      raise "No shop settings in config/shop.yml" if shop_hash.blank?

      shop_hash.freeze
    end
  end

  # Host the app is served from, for absolute URLs (asset host, mailer links,
  # uptime probes). CANONICAL_HOST (the custom domain, motzibread.com on the
  # Railway web service) wins; then RAILWAY_PUBLIC_DOMAIN (Railway's
  # *.up.railway.app host, set by Railway on a service with a public domain);
  # then shop.yml's app_domain.
  def self.app_domain(env = ENV)
    return env["CANONICAL_HOST"] if env["CANONICAL_HOST"].present?
    return env["RAILWAY_PUBLIC_DOMAIN"] if env["RAILWAY_PUBLIC_DOMAIN"].present?

    shop.app_domain
  end
end
