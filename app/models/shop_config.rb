# RailsSettings Model
class ShopConfig
  def self.shop_id
    ENV.fetch("SHOP_ID", "motzi")
  end

  def self.shop
    load_config_for_shop_id!(self.shop_id) # perf: reading from disk multiple times per request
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

  def self.load_config_for_shop_id!(shop_id)
    shop_hash = Rails.application.config_for(:shop, env: shop_id)
    # config_for returns nil (not {}) when shop.yml has no entry for the id
    raise "No shop settings for #{shop_id}" if shop_hash.blank?

    shop_hash.tap { |hash| hash[:id] = shop_id }
  end
end
