# Motzi

Neighborhood bakery's CSA site. Members browse menus, choose pickup days, and place orders.
This repo is **public**: never put real member names, emails or money in code, tests, PRs or screenshots.

## Conventions

- **Typecheck**: `bun run typecheck` (app only, default gate). `bun run typecheck:test` checks the test files too; both are gated in CI.
- **Database**: Never modify existing migrations. Always create a new one.
- **JSON APIs**: Responses use camelCase (via `olive_branch` gem). Use `jq` to parse JSON in the shell (not python3).
- **Complex SQL**: Lives in `app/sql_queries/` using ERB templates with the `sql_query` gem.
- **Logging**: Keep existing `console.log` statements. Do not delete or globally silence logs unless explicitly asked.
- **React tests**: Keep `act(...)` warnings as-is unless explicitly asked to change.
- If you run into Spring socket errors, then use `DISABLE_SPRING=1`. Otherwise dont use that and let spring do it's thing!
- **What's New** (skill `whats-new` has the how-to): every feature staff, pizza chefs or members would
  notice gets an entry in `config/whats_new.yml`, added in the same PR as the feature. That means a new
  page, menu item, panel or button, a new email or setting, or a fix that visibly changes what people
  see. Refactors, tooling and invisible fixes don't get one. Staff read it at `/admin/whats_new`
  ("What's new" tab, with a red dot until they've seen the newest entry); pizza chefs at
  `/admin/pizza/whats_new` (the link in the kitchen's header).
  - **Direct link:** every entry has `href` (the page) and `highlight` (a `data-whats-new="<key>"` tag
    on the new thing: an ERB element, an Arbre `panel "…", "data-whats-new": "<key>"`, a menu item's
    `html_options`, or a React element), so "Show me" lands on the feature with it pulsing
    (`app/javascript/lib/whatsNewHighlight.ts`, loaded by `admin_mobile.ts`, `menu.tsx` and the kitchen
    layout). For something on every record's page, use `example:` (`WhatsNewExamples`), never a
    hardcoded id.
  - **Audience no wider than the feature:** `admins` (staff: ActiveAdmin), `chefs` (the pizza kitchen:
    chefs and staff), `members` (anyone signed in). A feature on the member site that staff should know
    about can still be `admins`.
  - **PRs:** `prs: [ N ]` once the PR number exists, and `landed_by: [ <github login> ]` with it
    (required with `prs`; each login needs a name under `landers:` at the end of the file).
  - **Screenshots:** the best 1-3 from the PR, as WebP under `config/whats_new/screenshots/<folder>/`,
    where the folder is the entry's **title** parameterized with apostrophes dropped ("A menu's latest
    emails" → `a-menus-latest-emails`), not the `highlight` key. Checked against the audience: never
    real member names, emails or money. Served by `WhatsNewController#screenshot`, never from `public/`.
  - `bin/rails test test/models/whats_new_test.rb test/integration/whats_new_test.rb` checks the file,
    the tags, the folder and who can see what.

## Tests

Five suites. Rails, system, JS and worker tests run in CI on every PR; the visual suite runs monthly.

| Suite | Command | What it tests | Speed | CI? |
|-------|---------|---------------|-------|-----|
| **Rails** | `bin/rails test` | Models, controllers, mailers, jobs, SQL queries | ~40s | Yes |
| **System** | `bin/rails test:system` | Browser tests in `test/system` | — | Yes (`test_system` job) |
| **JS** | `bun test` | React components (menu, cart, builder, credits) via jsdom | ~3s | Yes |
| **Visual** | `bunx playwright test` | Email and marketing page screenshots judged by Claude Haiku | ~20s | Monthly + on demand (`LLM evals` workflow), never per PR |
| **Worker** | `bun test` in `cloudflare/workers/log-drain` | Log drain parsing, keys, filters | — | Yes (`test_workers` job, which also typechecks both workers) |

**Local CI**: `bin/ci` (steps in `config/ci.rb`) runs rubocop, Prettier (`bun run format:check`; fix with `bun run format`), ESLint (`bun run lint`), bundler-audit, brakeman, the Rails, JS and worker suites, and the typechecks in one go.

**Helpers**: `with_env("KEY" => "value") { … }` in `test/test_helper.rb` sets env vars for a block (`nil` unsets one). System tests check accessibility with `assert_no_accessibility_violations(label, within:, fail_on:)` (`ApplicationSystemTestCase`, axe; fails on `critical` by default). JS tests that wait on timers use `useFakeTimers`/`tick` from `test/javascript/support/clock.ts`.

**LLM evals** (skill `llm-evals`): run `bunx playwright test` after changing email templates (`.mjml`), `app/views/shared_mailer/` or the `_head.html.erb` styles; run `rake ai:eval` after changing `app/prompts/anomaly_detection.txt`, `ActivityFeed#to_text`, `AnomalyDetector` or the anomaly model. The anomaly eval replays production data (member PII): local only, never in GitHub Actions.

## Security

- **CSRF**: `ApplicationController` skips the check globally (so the JS error reporter needs no token), but `/admin` (every ActiveAdmin controller and `Admin::ErrorEventsController`, via `config/initializers/active_admin.rb`), Mission Control `/jobs` (`MissionControlBaseController`), `MarketingPagesController`, `MarketingPreviewController#destroy` and `ChangeRequestsController#create` turn it back on; a missing token is a 422. Admin forms, `button_to` and `data-method` links carry the token already. A hand-written `<form>` in Arbre needs a hidden `authenticity_token` (`form_authenticity_token`), and a React island mounted in admin must call `installCsrfHeader(axios)` (`app/javascript/lib/csrf.ts`) in its entrypoint. `test/integration/admin_csrf_test.rb` fails if an admin controller skips it.
- **Rate limits** (`config/initializers/rack_attack.rb`, tests in `test/integration/rack_attack_test.rb`): contact form and feedback 5/hour per IP, sign-in 10/min per IP and 20/hour per email, password reset 5/hour, sign-up 10/hour, guest orders (an `email` param) 10/hour per IP. They key on `req.ip`, which `CloudflareClientIp` sets to the visitor.
- **Orders** (`OrdersController`): quantities are 1-99 (and the database refuses below 1), a cart must be a list of lines, and each pickup day closes at its own deadline (admins aren't held to it).
- **Staff markdown**: menu notes and similar go through `Menu.markdown_html` (sanitized); the baker's note on `/menu` through DOMPurify. Staff powers read `session_user`, never the `?uid=` link's member.

## Design system

The **Motzi Design System** lives in Claude Design (not in this repo): https://claude.ai/design/p/d2b552b1-ff9d-4b5d-8f8d-eca059ebda5d (project id `d2b552b1-ff9d-4b5d-8f8d-eca059ebda5d`). Use it for any UI or email change. Claude can read it with the `DesignSync` tool (`list_files` / `get_file`; run `/design-login` once to authorize). Start with `readme.md` (brand, voice, visual rules), then `tokens/{colors,typography,spacing}.css`, `components/{app,menu,preorder,email,marketing}/*` (each has a `.prompt.md`), and `ui_kits/menu-app/` (ordering flow) and `ui_kits/pizza-preorder/` (pre-order flow, #408). The readme ends with "Reconciliation notes" explaining each token or component decision. Its `github.md` records which repo files each screen was synced from.

The tokens mirror `app/assets/stylesheets/_shop.scss` (app/Bootstrap variables), `application.scss`, `marketing.scss` and, for admin, `admin/_tokens.scss`. When you change a color, font or spacing value in the SCSS, update the design system too (and vice versa).

**Admin** (`/admin`, ActiveAdmin) wears it too and works on a phone (one 768px breakpoint, tables become cards). Read the `admin-styles` skill before changing an admin page's look.

Quick reference:
- **App** (`/menu`, emails): Motzi Purple `#352C63` (headings, primary), Motzi Red `#D5482C` (secondary, credits, CTA in email), Cream `#FFEED6` page (`#FFECD6` in email), Ink `#2E2927` text, white card. Red is rationed to the one money action per screen. Also: Ink Soft `#6B615B` for secondary text (use instead of `#999`, which fails contrast), Wheat `#F7E4C6` for selected/highlighted fills, Crust `#B8793A` for guest-chef/pre-order sections only, Line `#E9DCC6` hairlines, `--tap: 44px` minimum touch target. These five are SCSS variables and `--motzi-*` properties in `admin/_tokens.scss` only; `_shop.scss` has no variables for them, so member-side SCSS writes the hex with a comment (`#f7e4c6; // Wheat`). Raleway 400 body on new screens (300 fails contrast at small sizes), uppercase Raleway for section headers, Oswald 400 uppercase + `0.05rem` for buttons and prices, Oswald stamps for SOLD OUT / N LEFT. Single 680px white card on cream; small radii (2–4px controls, 6px cards); nearly flat shadows; the tilted −6° outlined "Currently Sold Out" sticker.
- **Marketing** (motzibread.com): dusty Purple `#5B4062`, Terracotta `#D3725F`, Brick `#A15745`, Warm Gray `#EDE9E1`; Mulish 300 body at 20px.
- **Voice**: warm "we" → "you", short playful microcopy ("3 left!", "We've got your order!"). Almost no icons: prefer words.

## PR Screenshots

PRs with visual changes include screenshots in the PR description (not comments). Take the shot, then attach it (full steps in the `pr-screenshots` skill):
```
bin/screenshot --device mobile /menu my-feature     # saves tmp/screenshots/my-feature--mobile.png
bin/screenshot --admin /admin/users admin-users     # saves tmp/screenshots/admin-users.png
pr-screenshots tmp/screenshots/my-feature--mobile.png   # from the PR's worktree, or add --pr <N>
```
`bin/screenshot` hits `http://localhost:3000` (`SCREENSHOT_BASE_URL` for another port) and adds `--<device>` to the name when `--device` is given. Phone width by default; before/after for visual fixes. Older PRs load their images from `refs/uploads/*`; never delete those refs.

## Deployment

Production is the **Railway** project `motzi` (Corridor workspace, environment `production`), serving https://motzibread.com through Cloudflare (proxied, SSL Full). Moved off Heroku on 2026-12-10 (#487).

- **`web`**: built from the `Dockerfile`; config in `.railway/railway.ts`. Puma runs Solid Queue inside it in async mode (`SOLID_QUEUE_IN_PUMA=1`, `config/puma.rb`), so there is no separate worker. The pre-deploy command `bin/rails release` migrates, bootstraps the Solid Queue tables and seeds; a failure there stops the deploy.
- **`Postgres`**: Railway Postgres 18, **not** Neon. No Redis — jobs, cache and ActionCable all run on it (Solid Queue, Solid Cache, Solid Cable). Its public TCP proxy (`RAILWAY_TCP_PROXY_DOMAIN:RAILWAY_TCP_PROXY_PORT` on the Postgres service) is how a laptop reaches it.
- **Deploys**: Railway auto-deploys `master` once CI passes ("Wait for CI"). Merging is deploying; there's no manual step. `railway deployment list --service web` shows recent deploys and their status.
- **Restart / roll back**: `railway restart --service web` restarts the latest deployment without rebuilding; `railway redeploy --service web` deploys it again as a new deployment (the pre-deploy `bin/rails release` runs again). To roll back, pick an earlier successful deployment in the Railway dashboard (web → Deployments → ⋯ → Rollback), or `git revert` the bad commit on `master` and let it deploy. The CLI has no rollback command. Migrations don't roll back with the code, so a rollback past one needs care.
- **Env vars** live on the Railway services (dashboard → service → Variables, or `railway variables --service web`), never in the repo. Reading them is fine; changing one redeploys the service.
- **Database access**: `bin/seed_local` (a copy of prod into the local `motzi` db). For a look at prod, `bin/prod-psql` (psql over the public proxy in a read-only session; it reads the credentials from `railway variables` and never prints them), e.g. `bin/prod-psql -c "select count(*) from orders"`.
- **Running code in production**: `railway ssh --service web -- <command>` runs inside the live container, e.g. `railway ssh --service web -- bin/rails runner 'puts Order.count'`. It needs an SSH key registered once (`railway ssh keys github`). `railway run <command>` is different: it runs **on your machine** with the service's env vars, and the web service's `DATABASE_URL` points at `postgres.railway.internal`, which only resolves inside Railway, so it can't reach the database.
- **Logs, mail, uptime, memory, backups, email archive, analysis replies**: skill `production-ops` (env vars, secrets rotation, how each works). Quick look: `bin/prod-logs --since 6h`, `bin/prod-logs --since 2d -q "Completed 5"` (5xx).

**Hosts and middleware**:
- `CANONICAL_HOST=motzibread.com` is set on Railway's `web` (`config/initializers/canonical_host.rb`): other hostnames (like the `*.up.railway.app` one) redirect to motzibread.com, but health checks (`/up`) and webhooks are still served.
- **Visitor IPs**: motzibread.com is proxied by Cloudflare, so without help the app would see Railway's edge (CDN77, 152.233.x.x) as every client. `CloudflareClientIp` (the first middleware, `config/initializers/cloudflare_client_ip.rb`) uses `CF-Connecting-IP` as the visitor address for `remote_ip`, rack-attack, Ahoy and error tracking.
- **Heroku (retired)**: the app `motzibread` runs only `heroku-redirect/`, a dependency-free Node server (one Basic dyno, $7/mo), not Rails. It redirects every request to motzibread.com: 301 for page loads, 308 for writes. Its README has the deploy steps (Platform API build from that folder, not the repo root). `bin/heroku-redirects` counts what it still redirects per day (people / bots / no UA), to know when to cancel it (#592). Its Postgres was deleted 2026-12-14; a final dump is at `s3://motzi/archive/heroku/motzibread-final-2026-12-14.dump`. Keep its SendGrid add-on until Resend is live: it provisioned the SendGrid account that is still one of the mail backups (`SENDGRID_PASSWORD`). Never treat Heroku as production again.

## AWS / S3

- **Bucket**: `motzi` in `us-east-1`. Active Storage (item images), plus `backups/postgres/` and `archive/` (both private).
- **IAM user**: `motzi-s3` — can read/write objects but cannot manage bucket policies
- **Config**: `config/storage.yml` (`amazon` service), credentials via `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`
- **Public prefix**: `s3://motzi/public/` is publicly readable. Everything else is private.

## Error tracking

We run a self-hosted error tracker (replaced Sentry). Errors land in the `error_events` table. Server-side capture is via a `Rails.error.subscribe` hook in `config/initializers/error_tracking.rb`; the browser reporter lives at `app/javascript/lib/errorReporter.ts` and POSTs to `/error_events`. Admin UI: `/admin/error_events`; detail pages also expose `.txt` (LLM-ready prompt) and `.json`.

To report a handled exception from a service or job, call `Rails.error.report(exception, handled: true, severity: :warning, context: {...})`. The subscriber persists it (severity `:info` is skipped).

**Regression tests for production errors:** before fixing an error event, write a failing test that reproduces it and cite the event in a comment or test name as `error_events #<id>` (several: `error_events #2048, #2214`); citations in bun tests under `test/javascript` count too. Resolve the event in admin only after that test lands. `railway ssh --service web -- bin/rails error_events:untested` lists resolved errors from the last 90 days that no test cites (`RegressionTestIndex`; test files ship in the Docker image, so it reads the deployed release's tests). Use `railway ssh`, not `railway run` (see Deployment). Each error event's release is `RAILWAY_GIT_COMMIT_SHA` (falls back to `GIT_COMMIT`, then `RAILWAY_DEPLOYMENT_ID`).

## Marketing site

The words on the marketing pages are editable in Admin → Marketing Site (`MarketingCopy`, `copy(:key)`), and admins edit the pages in place with **Edit page** (`MarketingPage`, `marketing_editor.ts`, #544). Everything stored for these pages goes through `MarketingCopy.utf8` (a binary string once 500'd every marketing page). Read the `marketing-site` skill before changing them; it also covers the contact form.

## Requests for Kyle (#544)

Admins and pizza chefs get an **Ask Kyle** button on the marketing pages, `/menu`, `/admin` and the pizza kitchen (`shared/_ask_kyle.html.erb`, `app/javascript/lib/askKyle.ts`). They tap things to pin them or circle a spot, write what should change, and Send. Requests are `ChangeRequest` rows (the picture of the marks is an Active Storage attachment); a chef sees only their own, admins see all. Kyle answers in Advanced → Requests for Kyle, and the reply shows under the request on the page. Each new request is also emailed to Kyle alone (`ChangeRequestMailer`, to `OpsMailer.kyle_email`, never `email_list`).

```
bin/change-requests                              # open requests in production (railway ssh)
bin/change-requests show ID                      # one in full; picture saved to tmp/change_requests/ID.jpg
bin/change-requests reply ID "What changed" --pr 545     # or --issue 544, or a full GitHub link
bin/change-requests reply ID "Why not" wontfix   # status: done (default), wontfix, open
bin/change-requests --local ...                  # the local dev database
```

**Every request closed as done must link the PR or GitHub issue that resolved it.** `reply` refuses `done` without `--pr` or `--issue` (so does the rake task and `ChangeRequest#reply!(require_link: true)`). `wontfix` and `open` (a question back) need no link. Look at the picture before acting (pen marks exist only there; it is the marks on white, so open the request's link at its viewport size to see what's under them). Reply only once the change is live.

## Dev

- `bin/dev` starts web (port 3000, or the next free one if it's taken), Vite (port 3046) and Solid Queue (`bin/jobs start --mode async`: one process, like production's in-Puma async mode). Development schedules only local-only recurring jobs (`config/recurring.yml`): never add backups, the anomaly report, uptime probes or the email archive there.
- **Admin login** (dev only): `GET /dev/login_as_admin` — signs in as admin, no password. Useful for Playwright. The `verify` skill has the flows worth driving.

## MCP Notes

- **github**: `.mcp.json` passes `GITHUB_TOKEN` to the GitHub MCP; `.envrc` (direnv) exports it from `gh auth token`, so with direnv allowed and `gh` logged in there's nothing to set.
- **postgres**: MCP connects to `postgres://localhost/motzi` (local dev DB).
- **context7**: No auth needed — provides live Rails, React, Stripe docs.

## Worktrees

Feature work uses git worktrees in `.claude/worktrees/<name>` (symlink `.env` in: `ln -s ../../../.env .env`).

- **JS deps**: run `bun install` first. `bin/rails test` builds the JS with Vite before forking, and without `node_modules` it stalls instead of failing
- **Bundler lockfile**: use `BUNDLE_GEMFILE=$PWD/Gemfile bundle lock --update` so bundler writes to the worktree, not the main repo
- **Tests**: automatic. In a worktree, `bin/rails`/`bin/rake` disable Spring and the test DB defaults to `motzi_test_<worktree dir>` (`lib/worktree_env.rb`; `TEST_DATABASE` still overrides). Run `bin/rails db:test:prepare` once, then `bin/rails test`. Concurrent runs on the same test DB wait for each other (`test/support/test_db_lock.rb`) and print "Another test run is using …"; that's expected, not a hang.
- The dev DB `motzi` is shared by every worktree and the main checkout.

## Session Start

At the start of each conversation, launch the `prod-status` skill as a background agent to check for operational issues. Report findings before diving into work.

## Issues and PRs

- Plan in GitHub Issues (`gh issue list`), not design docs in the repo. Between tasks, feel free to suggest an open issue worth tackling next.
- PRs reference their issue (`Refs #123`, or `Closes #123` when the PR completes it).
- **What's New entry**: if staff, pizza chefs or members would notice the change, the PR adds its entry to `config/whats_new.yml` (see Conventions) before it merges. No separate follow-up PR.
- **Before commit**: run the Rails tests (they're fast) and fix any errors; if you changed email templates or mailer styles, run the visual tests too.
- **After push**: check CI in the background: `gh pr checks --watch --fail-fast`. Don't pipe it through `tail`/`head`, which replaces its exit status, and don't filter runs by `status != "completed"`, which silently skips a run that already failed. If anything fails, investigate and fix.
