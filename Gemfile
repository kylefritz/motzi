source "https://rubygems.org"
git_source(:github) { |repo| "https://github.com/#{repo}.git" }

ruby "3.3.13"

#
# please keep gems sorted; include comment for why a gem is needed
#
gem "activeadmin", "~> 3.4" # admin ui
gem "ahoy_email", "~> 1.1.1" # email analytics (v2 sadly removes open tracking)
gem "ahoy_matey" # analytics
gem "anthropic" # Claude API for anomaly detection
gem "aws-sdk-s3", require: false # for s3/active storage
gem "bcrypt", "~> 3.1.7" # for devise
gem "blazer" # analytics
gem "bootsnap", ">= 1.4.4", require: false # Reduces boot times through caching; required in config/boot.rb
gem "bootstrap", "~> 4.3.1" # nice style
gem "concurrent-ruby", "~> 1.3", ">= 1.3.7" # was pinned to 1.3.4 for the pre-Rails-7.1 logger issue; 1.3.7+ fixes lock CVEs
gem "devise" # for authentication
gem "gon" # rails variables in javascript
gem "hashid-rails" # lookup models by hashid
gem "image_processing", "~> 2.1" # Active Storage variants (item thumbnails in admin)
gem "jbuilder", "~> 2.7" # Build JSON APIs with ease. Read more: https://github.com/rails/jbuilder
gem "json", "~> 2.21", ">= 2.21.2" # json 3.0 (Sep 2026) dropped the positional options hash and breaks ActiveSupport::JSON.decode on Rails 8.1.3; 2.21.2 has the CVE fix
gem "mission_control-jobs" # job UI for ActiveJob backends
gem "mjml-rails" # responsive email templates with MJML
gem "mrml" # Rust MJML binary (no Node dependency)
gem "naturalsort", require: "natural_sort_kernel" # implements a natural, human-friendly alphanumeric sort
gem "octokit", "~> 10.0", require: false # GitHub API for git commit history in anomaly detection; required in ActivityFeed#github_commits
gem "olive_branch" # convert snake_case to camelCase for json
gem "paper_trail" # audits
gem "pg", ">= 0.18", "< 2.0"
gem "progress_bar" # progress output in lib/tasks/s3.rake (and old data migrations)
gem "puma", "~> 8.0" # web/app server
gem "rack-attack" # block scanner traffic / rate limit
gem "rails", "~> 8.1.3"
gem "rails-settings-cached" # site-wide settings
gem "redcarpet" # markdown the baker's note in admin
gem "ruby-vips", require: false # libvips bindings for image_processing 2.x (no longer a hard dependency); Active Storage requires it when its vips transformer loads
gem "sass-rails", "~> 6" # css
gem "solid_cable", "~> 4.0" # database-backed ActionCable adapter (no Redis)
gem "solid_cache" # Postgres-backed Rails cache store (no Redis/Memcached)
gem "solid_queue" # database-backed ActiveJob backend (Rails 7.2+)
gem "sql_query" # load SQL queries from erb templates
gem "stripe", "~> 19.6" # accept credit cards; tests stub api.stripe.com with WebMock (test/support/stripe_stubs.rb)
gem "vite_rails", "~> 3.11" # build JS with Vite (app/javascript/entrypoints); hooks into assets:precompile

# pizza box labels (PizzaKitchen::LabelsPdf)
gem "prawn", "~> 2.4.0" # 2.5 needs bigdecimal 3, a downgrade for the whole app
gem "matrix" # prawn 2.4 loads it without declaring it; without this it's only here through a test gem

group :development, :test do
  gem "dotenv-rails" # load secrets `.env` file (ask kyle for it; not checked into git)
  gem "json-schema" # make sure json objects have the right schema
  gem "letter_opener_web" # nice place to preview emails
  gem "minitest", "~> 5.0" # pinned to 5.x — minitest 6 breaks parallel tests with DRb
end

group :development do
  gem "brakeman" # static security analysis
  gem "bundler-audit" # check gems for known vulnerabilities
  gem "foreman" # run Procfile.dev (Rails + bun watch) locally
  gem "listen", "~> 3.3" # listen to changes on a file
  gem "rack-mini-profiler", "~> 5.0", ">= 5.0.2" # request profiling UI compatible with modern Rack/Rails
  gem "spring"   # Spring speeds up development by keeping your application running in the background. Read more: https://github.com/rails/spring
  gem "rubocop-rails-omakase" # Rails 8 default rubocop config
  gem "web-console", ">= 4.1.0" # Access an interactive console on exception pages or by calling 'console' anywhere in the code.
end

group :test do
  gem "pdf-reader" # reads the pizza label PDFs back
  gem "capybara", ">= 3.26" # Adds support for Capybara system testing and selenium driver
  gem "selenium-webdriver", ">= 4.0.0.rc1"
  gem "simplecov", require: false # coverage report (report-only, no minimum); enabled with COVERAGE=1
  gem "vcr" # record and replay HTTP interactions for tests
  gem "webmock" # stub HTTP requests in tests
end

# Reads and writes the email-log archive (Parquet on S3, see EmailArchive).
# Compiles against libduckdb: the Dockerfile and CI install it, and on a Mac
# `brew install duckdb`. Where libduckdb is missing, skip this group
# (BUNDLE_WITHOUT=development:test:email_archive, as the retired Heroku app
# does) and the archive features turn themselves off.
group :email_archive do
  gem "duckdb", require: false
end
