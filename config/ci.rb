# Local CI (Rails 8.1): run the same checks as .github/workflows/ci.yml with `bin/ci`.

CI.run do
  step "Style: Ruby", "bin/rubocop"
  step "Style: JS/TS", "bun run format:check"
  step "Lint: JS/TS", "bun run lint"

  # --update fetches the latest advisories first, as a fresh CI runner does.
  step "Security: Gem audit", "bin/bundler-audit check --update"
  step "Security: Brakeman code analysis", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"

  step "Contract: schema types up to date", "bin/generate_schema_types && git diff --exit-code app/javascript/types/api.generated.ts"

  # COVERAGE=1 writes a report-only SimpleCov report to coverage/index.html (no minimum).
  step "Tests: Rails", "COVERAGE=1 bin/rails test --profile 10"
  step "Tests: JS", "bun run test"
  step "Typecheck", "bun run typecheck"
  step "Typecheck: tests", "bun run typecheck:test"

  # The Cloudflare workers, as ci.yml's test_workers job runs them (only log-drain has tests).
  step "Workers: log-drain", "cd cloudflare/workers/log-drain && bun install --frozen-lockfile && bun run typecheck && bun test"
  step "Workers: reply-ingress", "cd cloudflare/workers/reply-ingress && bun install --frozen-lockfile && bun run typecheck"
end
