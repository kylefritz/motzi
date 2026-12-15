ENV["RAILS_ENV"] ||= "test"

# Coverage is report-only (no minimum). Must start before the app loads.
if ENV["COVERAGE"]
  require "simplecov"
  SimpleCov.start "rails" do
    enable_coverage :branch
    # `parallelize` forks workers; SimpleCov's at_fork hook gives each one its
    # own command name and merges all results into one report at exit.
    merge_subprocesses true
  end
end

require_relative "../config/environment"
require "rails/test_help"
require_relative "support/vcr_setup"
require_relative "support/stripe_stubs"
require_relative "support/test_db_lock"
require_relative "support/route_assertions"
require_relative "support/model_helpers"

# Held until the process (and its forked workers) exit.
TEST_DB_LOCK = TestDbLock.acquire!(ActiveRecord::Base.connection_db_config.database)

# Build Vite assets (if stale) once, before `parallelize` forks; otherwise each
# worker's first page render would race to auto-build public/vite-test.
ViteRuby.commands.build || abort("Vite build failed; see the log above")

# Resolve the Sprockets assets once too. Otherwise every worker compiles (cold
# tmp/cache/assets, as in CI) or re-resolves them itself the first time it
# renders a page, all at once. Forked workers inherit the result: about 3s off
# a 15s run and 15+ CPU-seconds less, measured 2026-11-11.
%w[application.css marketing.css active_admin.css active_admin.js].each do |asset|
  Rails.application.assets.find_asset(asset) || abort("Sprockets couldn't find #{asset}")
end
# The precompile list every stylesheet_link_tag checks (check_precompiled_asset)
# is memoized on first use. Build it here too, or each worker builds it on its
# first page render: that made the first page test in every worker 3-20s
# (home_controller_test, error_events_test...), measured 2026-12-14.
Rails.application.precompiled_assets

# json-schema still defaults to MultiJson and warns about it; use the stdlib JSON directly.
JSON::Validator.use_multi_json = false

class ActiveSupport::TestCase
  # Run tests in parallel with specified workers
  parallelize(workers: :number_of_processors)
  parallelize_setup do |worker|
    %w[db/queue_schema.rb db/cable_schema.rb].each do |path|
      schema_path = Rails.root.join(path)
      load(schema_path) if File.exist?(schema_path)
    end
  end

  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  fixtures :all
  include ModelHelpers

  # Add more helper methods to be used by all tests here...

  # Suppress external API calls in tests. GitHub token is cleared so
  # ActivityFeed#git_commits_text skips the Octokit call (it already
  # handles a missing token gracefully). Tests that need real GitHub
  # responses should use a VCR cassette instead.
  setup do
    @original_github_token = ENV["GITHUB_TOKEN"]
    ENV["GITHUB_TOKEN"] = nil

    # RailsSettings caches values (e.g. menu_id) in memory, surviving the
    # transactional fixture rollback. Clearing only in teardown still let the
    # first test in a worker read a polluted cache, so clear before each test
    # too (#342).
    Setting.clear_cache
  end

  teardown do
    ENV["GITHUB_TOKEN"] = @original_github_token
    Setting.clear_cache
  end

  # Sets ENV for the block and puts the old values back after it, even if it
  # raises. A nil value unsets the variable.
  #   with_env("OPS_MAIL_FROM" => "Robot <robot@example.com>", "DYNO" => nil) { ... }
  def with_env(vars)
    original = vars.keys.index_with { |key| ENV[key] }
    vars.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    original&.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def validate_json_schema(object_name, json, strict: true)
    schema_directory = "#{Dir.pwd}/test/schemas"
    schema_path = "#{schema_directory}/#{object_name}.json"
    # with the `:strict` option, all properties are condisidered to have `"required": true`
    # and all objects `"additionalProperties": false`.
    # `strict: false` still rejects unknown keys but honors the schema's `required`
    # list, for payloads with optional fields (e.g. error_event_request).
    options = strict ? { strict: true } : { noAdditionalProperties: true }
    JSON::Validator.validate!(schema_path, json, **options)
  end

  # SQL queries run by the block, counted exactly like Rails'
  # assert_queries_count (skips SCHEMA and query-cache hits). Use it to take a
  # baseline, then assert_queries_count(baseline) after growing the data, so
  # guards catch N+1s instead of freezing a magic number.
  def count_queries(&block)
    ActiveRecord::Base.lease_connection.materialize_transactions
    counter = ActiveRecord::Assertions::QueryAssertions::SQLCounter.new
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    counter.log.size
  end

  def assert_el_count(expect_count, css, msg = nil)
    @html = document_root_element.css(css)
    if expect_count != @html.count
      puts document_root_element.css("#main_content")
      puts "looking for $(#{css})"
    end
    assert_equal expect_count, @html.count, msg
  end

  EMAIL_MODEL_COUNTS = [ "ApplicationMailer.deliveries.count", "Ahoy::Message.count" ]
  def assert_email_sent(num_emails = 1, msg = "emails delivered & audited in ahoy", &block)
    perform_enqueued_jobs do
      assert_difference(EMAIL_MODEL_COUNTS, num_emails, msg) do
        block.call
      end
    end
  end
  def refute_emails_sent(&block)
    perform_enqueued_jobs do
      assert_no_difference EMAIL_MODEL_COUNTS do
        block.call
      end
    end
  end

  def assert_commented(num = 1, &block)
    assert_difference "ActiveAdmin::Comment.count", num, "Assert comments created" do
        block.call
    end
  end

  def assert_ordered(&block)
    assert_difference "Order.count", 1, "order created" do
      block.call
    end
  end
  def refute_ordered(&block)
    assert_no_difference "Order.count" do
      block.call
    end
  end

  def travel_to_week_id(week_id, &block)
    travel_to(Time.zone.from_week_id(week_id)) do
      block.call
    end
  end

  # The pizza_night fixture opens for orders once its week's regular menu has
  # been emailed (#489). That menu isn't a fixture: many tests file menus
  # under the current week, and pizza night's week is 26w50.
  def email_pizza_week_menu!(emailed_at: Time.zone.parse("2026-12-07 10:00"))
    Menu.create!(name: "week_26w50", week_id: "26w50", emailed_at: emailed_at)
  end

  # Files a fixture menu under another week and moves its pickup days (and
  # deadlines) with it, so the label and the pickup days still agree.
  def refile_menu(menu, week_id)
    shift = Time.zone.from_week_id(week_id) - Time.zone.from_week_id(menu.week_id)
    menu.pickup_days.each do |day|
      day.update!(pickup_at: day.pickup_at + shift, order_deadline_at: day.order_deadline_at + shift)
    end
    menu.update!(week_id: week_id)
    menu
  end

  def travel_to_day_time(day, time, &block)
    days = { sun:   "11-10",
            mon:   "11-11",
            tues:  "11-12",
            wed:   "11-13",
            thurs: "11-14",
            fri:   "11-15",
            sat:   "11-16" }
    assert days.include?(day), "pick a known day"

    datetime_str = "2019-#{days[day]} #{time} EST"
    date_time = DateTime.parse(datetime_str)

    travel_to(date_time) do
      block.call
    end
  end
end
