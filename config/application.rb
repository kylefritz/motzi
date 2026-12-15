require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Motzi
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # PaperTrail stores versions as YAML and loads them with these classes
    # allowed. Timestamps load as Time and prices as BigDecimal; with only the
    # default (Symbol), `version.reify` raised Psych::DisallowedClass.
    config.active_record.yaml_column_permitted_classes = [ Symbol, Time, Date, BigDecimal ]

    # Settings in config/environments/* take precedence over those specified here.
    # Application configuration can go into files in config/initializers
    # -- all .rb files in that directory are automatically loaded after loading
    # the framework and any gems in your application.

    # OliveBranch converts snake_case to camelCase
    rails_routes = ->(env) { env["PATH_INFO"].match(/^\/rails/) }
    config.middleware.use OliveBranch::Middleware, inflection: "camel", exclude_params: rails_routes, exclude_response: rails_routes

    # zeitwerk makes ruby file autoloading better?
    config.autoloader = :zeitwerk

    config.time_zone = "Eastern Time (US & Canada)"

    # Keep finished jobs for 35 days: the activity feed and anomaly report read
    # them for this week and the four before it. Matches the
    # clear_solid_queue_finished_jobs task in config/recurring.yml.
    config.solid_queue.clear_finished_jobs_after = 35.days

    # Route errors to ErrorsController instead of static pages
    config.exceptions_app = self.routes
  end
end
