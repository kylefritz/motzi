# syntax=docker/dockerfile:1
# Production image for Railway (#487). The retired Heroku app (a redirect
# only, see Procfile) still builds from buildpacks and ignores this file.

ARG RUBY_VERSION=3.3.13
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

# Runtime packages: libpq for pg, libvips for Active Storage variants,
# poppler-utils (pdftoppm) so a PDF item image gets a picture of its first
# page (Heroku's activestorage-preview buildpack did this; without it the
# preview URL 500'd, error_events #4142), jemalloc to keep Ruby's memory flat
# in a small container.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips libpq5 poppler-utils && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

ENV RAILS_ENV="production" \
    RACK_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so" \
    RAILS_SERVE_STATIC_FILES="1"

FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config unzip && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Bun builds the Vite bundle during assets:precompile (vite_ruby finds bun.lock).
ARG BUN_VERSION=1.4.2
ENV BUN_INSTALL=/usr/local/bun
ENV PATH=/usr/local/bun/bin:$PATH
RUN curl -fsSL https://bun.sh/install | bash -s -- "bun-v${BUN_VERSION}"

# libduckdb for the duckdb gem (EmailArchive). Checksums from
# duckdb.org/docs/2.0/installation.html; bump all three together with the gem.
ARG DUCKDB_VERSION=2.0.1
RUN arch=$(dpkg --print-architecture) && \
    case "$arch" in \
      amd64) sum=e25502612fed533a243b61f23a2a574daad030e7e88906222a5f0ab30d06769e ;; \
      arm64) sum=811e8b4d0226f5e531f583aadc798070ffb33b350e3823be563a2ebeb2c68593 ;; \
      *) echo "no libduckdb for $arch" && exit 1 ;; \
    esac && \
    curl -fsSL -o /tmp/duckdb.tar.gz "https://install.duckdb.org/v${DUCKDB_VERSION}/duckdb-shared-libs-linux-${arch}.tar.gz" && \
    echo "$sum  /tmp/duckdb.tar.gz" | sha256sum -c - && \
    mkdir -p /tmp/duckdb && tar -xzf /tmp/duckdb.tar.gz -C /tmp/duckdb && \
    cp /tmp/duckdb/*.h /usr/local/include/ && cp /tmp/duckdb/libduckdb.so /usr/local/lib/ && \
    ldconfig && rm -rf /tmp/duckdb /tmp/duckdb.tar.gz

COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

COPY package.json bun.lock ./
RUN bun install --frozen-lockfile

COPY . .

RUN bundle exec bootsnap precompile app/ lib/

# Builds the Vite bundle into public/vite. No database or real secrets needed.
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# Keep tmp/cache/bootsnap (written by the two bootsnap precompiles above) so
# the app boots warm; drop the rest of the build cache (Sprockets, Vite).
RUN rm -rf node_modules && \
    find tmp/cache -mindepth 1 -maxdepth 1 ! -name bootsnap -exec rm -rf {} +

FROM base

# Postgres 18 client for the nightly pg_dump backup (DbBackup). pg_dump must be
# the server's major version (18) or newer, and Debian ships an older one, so it
# comes from the PGDG apt repo. The signing key's fingerprint is checked before
# apt trusts it; gnupg is only needed for that check and is removed after.
ARG PGDG_KEY_FINGERPRINT=B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y gnupg && \
    curl -fsSL -o /tmp/pgdg.asc https://www.postgresql.org/media/keys/ACCC4CF8.asc && \
    gpg --show-keys --with-colons /tmp/pgdg.asc | awk -F: '$1 == "fpr" { print $10; exit }' | grep -qx "$PGDG_KEY_FINGERPRINT" && \
    gpg --dearmor -o /usr/share/keyrings/pgdg.gpg /tmp/pgdg.asc && \
    . /etc/os-release && \
    echo "deb [signed-by=/usr/share/keyrings/pgdg.gpg] https://apt.postgresql.org/pub/repos/apt ${VERSION_CODENAME}-pgdg main" > /etc/apt/sources.list.d/pgdg.list && \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y postgresql-client-18 && \
    apt-get purge -y --auto-remove gnupg && \
    rm -rf /tmp/pgdg.asc /root/.gnupg /var/lib/apt/lists /var/cache/apt/archives && \
    pg_dump --version

COPY --from=build /usr/local/lib/libduckdb.so /usr/local/lib/libduckdb.so
RUN ldconfig
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

# Run as a non-root user. test/ stays in the image on purpose:
# RegressionTestIndex (rake error_events:untested) reads it in production.
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    mkdir -p tmp log && chown -R rails:rails tmp log
USER 1000:1000

EXPOSE 3000
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]
