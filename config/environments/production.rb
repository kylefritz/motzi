require "active_support/core_ext/integer/time"
require_relative "../../app/models/shop_config"
require_relative "../../lib/fingerprinted_asset_cache"
require_relative "../../lib/log_shipper"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot. This eager loads most of Rails and
  # your application in memory, allowing both threaded web servers
  # and those relying on copy on write to perform better.
  # Rake tasks automatically ignore this option for performance.
  config.eager_load = true

  # Full error reports are disabled and caching is turned on.
  config.consider_all_requests_local       = false
  config.action_controller.perform_caching = true

  # Ensures that a master key has been made available in either ENV["RAILS_MASTER_KEY"]
  # or in config/master.key. This key is used to decrypt credentials (and other encrypted files).
  # config.require_master_key = true

  # Disable serving static files from the `/public` folder by default since
  # Apache or NGINX already handles this.
  config.public_file_server.enabled = ENV["RAILS_SERVE_STATIC_FILES"].present?
  # Vite tags are <script type="module" crossorigin>, which browsers fetch in
  # CORS mode. Allow it so pages on a host other than asset_host still load JS.
  config.public_file_server.headers = { "access-control-allow-origin" => "*" }
  # Fingerprinted files (/assets, /vite/assets) get a one-year immutable
  # Cache-Control; without it browsers refetched the CSS and images on every
  # page. Not set in the hash above, which applies to every file in public/,
  # including favicon.ico and 500.html. Outermost, so it sees the response of
  # whichever middleware serves the file.
  config.middleware.insert_before 0, FingerprintedAssetCache

  # Compress CSS using a preprocessor.
  # config.assets.css_compressor = :sass

  # Do not fallback to assets pipeline if a precompiled asset is missed.
  config.assets.compile = false

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # CANONICAL_HOST > HEROKU_APP_DEFAULT_DOMAIN_NAME > HEROKU_APP_NAME > shop.yml; see ShopConfig.app_domain.
  app_domain = ShopConfig.app_domain
  config.asset_host = "https://#{app_domain}"

  # Specifies the header that your server uses for sending files.
  # config.action_dispatch.x_sendfile_header = 'X-Sendfile' # for Apache
  # config.action_dispatch.x_sendfile_header = 'X-Accel-Redirect' # for NGINX

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :amazon

  # Mount Action Cable outside main process or domain.
  # config.action_cable.mount_path = nil
  # config.action_cable.url = 'wss://example.com/cable'
  # config.action_cable.allowed_request_origins = [ 'http://example.com', /http:\/\/example.*/ ]

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true
  # The platform healthcheck calls /up over plain HTTP inside its network.
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # :debug logged every SQL query, which pushed everything else out of
  # Heroku's 1,500-line buffer within minutes. Logs now also go to the log
  # drain (30 days, see LogDrain and LogShipper). Set RAILS_LOG_LEVEL=debug to dig into a
  # problem.
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prepend all log lines with the following tags.
  config.log_tags = [ :request_id ]

  # Use a different cache store in production.
  config.cache_store = :solid_cache_store

  # Use Solid Queue for Active Job.
  config.active_job.queue_adapter = :solid_queue

  # Setup the mailer config
  # https: the site forces SSL, so plain http links (and email images) only redirect
  config.action_mailer.default_url_options = { host: app_domain, protocol: "https" }
  config.action_mailer.perform_caching = false
  config.action_mailer.perform_deliveries = ENV["SENDGRID_USERNAME"].present?
  # from send grid
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.smtp_settings = {
    user_name: ENV["SENDGRID_USERNAME"],
    password: ENV["SENDGRID_PASSWORD"],
    domain: ShopConfig.shop.marketing_domain,
    address: "smtp.sendgrid.net",
    port: 587,
    authentication: :plain,
    enable_starttls_auto: true
  }

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Send deprecation notices to registered listeners.
  config.active_support.deprecation = :notify

  # Log disallowed deprecations.
  config.active_support.disallowed_deprecation = :log

  # Tell Active Support which deprecation messages to disallow.
  config.active_support.disallowed_deprecation_warnings = []

  # Use default logging formatter so that PID and timestamp are not suppressed.
  config.log_formatter = ::Logger::Formatter.new

  # Use a different logger for distributed setups.
  # require 'syslog/logger'
  # config.logger = ActiveSupport::TaggedLogging.new(Syslog::Logger.new 'app-name')

  # Always log to STDOUT for 12-factor style runtime logging.
  # This keeps web and worker process logs unified in platform log drains.
  # Off Heroku (Railway has no drain), LOG_SHIP_URL also tees each line to
  # the log drain worker; see LogShipper.
  logger           = ActiveSupport::Logger.new(LogShipper.tee(STDOUT))
  logger.formatter = config.log_formatter
  config.logger    = ActiveSupport::TaggedLogging.new(logger)

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false
end
