# Motzi

Neighborhood bakery's CSA site. Members browse menus, choose pickup days, and place orders.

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
  - **Screenshots:** the best 1-3 from the PR, as WebP under `config/whats_new/screenshots/<key>/`,
    checked against the audience. This repo is public, so never real member names, emails or money.
    Served by `WhatsNewController#screenshot`, never from `public/`.
  - `bin/rails test test/models/whats_new_test.rb test/integration/whats_new_test.rb` checks the file,
    the tags, the folder and who can see what.

## Tests

There are five test suites. Rails, system, JS and worker tests run in CI on every PR; the visual suite runs monthly.

| Suite | Command | What it tests | Speed | CI? |
|-------|---------|---------------|-------|-----|
| **Rails** | `bundle exec rails test` | Models, controllers, mailers, jobs, SQL queries | ~35s | Yes |
| **System** | `bin/rails test:system` | Browser tests in `test/system` | — | Yes (`test_system` job) |
| **JS** | `bun test` | React components (menu, cart, builder, credits) via jsdom | ~3s | Yes |
| **Visual** | `bunx playwright test` | Email template and marketing page screenshots — mobile (iPhone 14) & desktop | ~20s | Monthly + on demand (`LLM evals` workflow), never per PR |
| **Worker** | `bun test` in `cloudflare/workers/log-drain` | Log drain parsing, keys, filters | — | Yes (`test_workers` job, which also typechecks both workers) |

**Local CI**: `bin/ci` (Rails 8.1 local CI, steps in `config/ci.rb`) runs rubocop, Prettier (`bun run format:check`; fix with `bun run format`), ESLint with react-hooks (`bun run lint`), bundler-audit, brakeman, the Rails and JS suites, and the typecheck in one go.

### Visual tests

Playwright screenshots all 6 email templates and 4 marketing pages (home, about, subscribe, contact) at mobile and desktop viewports, then sends each screenshot to Claude Haiku for visual QA (checks for overlapping text, broken layout, clipped content). Each run is 20 Haiku calls, so it never runs per PR.

**Cadence:** the `LLM evals` workflow (`.github/workflows/llm-evals.yml`) runs it on the 1st of each month and on demand (Actions → LLM evals → Run workflow, or `gh workflow run llm-evals.yml`). CI loads the committed test fixtures into a throwaway dev database, so no production data is involved; the mailer previews only need one order, credit item, user, menu and analysis. CI retries a failed test once (a fresh Haiku judgment). Needs the `ANTHROPIC_API_KEY` repo secret.

```
bunx playwright test                              # run all (20 tests: 6 emails + 4 marketing pages, × 2 viewports)
bunx playwright test --project mobile             # mobile only
bunx playwright test --grep "havent_ordered"       # single email
```

**When to run locally:** after changing email templates (`.mjml`), shared mailer partials (`app/views/shared_mailer/`), or the `_head.html.erb` styles.

**Requirements:** Rails on localhost:3000 (`PLAYWRIGHT_BASE_URL` to override), `ANTHROPIC_API_KEY` in `.env`, Chromium (`bunx playwright install chromium`).

**Files:**
- `playwright.config.ts` — project config (mobile/desktop viewports)
- `test/visual/email-screenshots.spec.ts`, `test/visual/marketing-screenshots.spec.ts` — the tests
- `test/visual/email-check-prompt.txt`, `test/visual/marketing-check-prompt.txt` — Claude's visual QA prompts (edit to tune what it checks)
- `test/visual/screenshots/` — output (gitignored)

### Anomaly report eval

`rake ai:eval` replays the nightly anomaly report agent against labeled historical weeks (real prod data via `bin/seed_local`) and grades each report on three axes: status accuracy (deterministic parse), required findings caught, and noise violations (false alarms). Findings are judged by Claude Haiku (`ANOMALY_JUDGE_MODEL` to override). Models: the report runs on Sonnet 5.5 (`AnomalyDetector::DEFAULT_MODEL`, switchable in `/admin/activity_feed`); the judge, the spam scan and the visual QA run on Haiku 5.5.

```
rake ai:eval                # all labeled weeks (~$2.50, ~5 min at EVAL_THREADS=3)
rake "ai:eval[26w14]"       # one week
rake ai:eval_report         # re-print last scorecard + failure details
rake "ai:eval_dry[26w14]"   # show prompt without calling Claude
rake ai:eval_baseline       # accept the latest scorecard as the baseline (no API calls; FILE=... to pick one)
```

**Free replay (no API spend):** when tuning the prompt or the feed, replay weeks with in-session agents before paying for `rake ai:eval`. `rake "ai:dump_prompts[26w46 26w45]"` writes each week's exact system prompt and user message to `tmp/ai_eval/prompts/<week>.txt` (no argument: every labeled week). Give each file to a subagent on the report's model (Sonnet) with the instruction to answer as that API call would, using nothing but the file, and write the report to a file; then grade the reports against `test/anomaly_expectations.yml` yourself. To replay current production data, run `bin/seed_local` (it replaces the local `motzi` database with a copy of Railway prod), then `rake "ai:dump_prompts[...]"`. To keep your dev database as it is, load prod into a second one instead: `bin/seed_local --db motzi_eval`, then `DATABASE_URL=postgres://localhost/motzi_eval rake "ai:dump_prompts[...]"`. A replay can't set the API's effort level and isn't the regression gate: run `rake ai:eval` once before accepting a new baseline.

**Regression gate:** `test/anomaly_eval_baseline.yml` records the last accepted outcome per week: whether the status matched, plus caught/missed for each `must_flag` and clean/violated for each `must_not_flag`. After scoring, `rake ai:eval` prints regressed, improved, flaky and unchanged weeks, and **exits non-zero if anything that was good in the baseline went bad**. Comparison is per item, so a week with a known miss still fails if a different item regresses. Improvements, new weeks and new labels never fail the run.
- *Noise policy:* status regressions fail immediately. The status is parsed deterministically from the report. Findings verdicts come from the Haiku judge, which can flip on identical text, so a week whose only regressions are findings gets its saved report re-judged once (the agent is not re-run). It fails only if the regression survives; otherwise it's reported as FLAKY. Logic and tests: `AnomalyEvalBaseline`, `test/services/anomaly_eval_baseline_test.rb`.
- *Accepting changes:* when a regression is intended (e.g. a label or prompt change), or to seed the baseline the first time, run `rake ai:eval_baseline` and commit the YAML. A single-week run only refreshes that week. Errored weeks are never written.

**Cadence: monthly or on demand, local only.** The eval replays real production data (`bin/seed_local`, which includes member PII), so it must never run in GitHub Actions or any other third-party runner, and CI gets no Railway credentials. On the 1st of each month the `LLM evals` workflow opens (or comments on) a "Monthly LLM eval run" issue with the commands.

**Ground truth:** `test/anomaly_expectations.yml` — per week: `expected_status`, `must_flag` (real incidents the report must catch), `must_not_flag` (noise it must not raise as findings). Labels are derived from real history: stored nightly analyses, operator replies, error_events, rapid-duplicate email checks, and incident-fix commits. Update labels when a new real incident happens or a new noise pattern is identified.

**When to run:** after changing `app/prompts/anomaly_detection.txt`, `ActivityFeed#to_text`, `AnomalyDetector`, or the anomaly model setting. Requires `ANTHROPIC_API_KEY` and a seeded local DB.

## AWS / S3

- **Bucket**: `motzi` in `us-east-1` — used by Active Storage for item images
- **IAM user**: `motzi-s3` — can read/write objects but cannot manage bucket policies
- **Config**: `config/storage.yml` (`amazon` service), credentials via `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`
- **Public prefix**: `s3://motzi/public/` is publicly readable. Everything else (Active Storage files) is private.
## Design system

The **Motzi Design System** lives in Claude Design (not in this repo): https://claude.ai/design/p/d2b552b1-ff9d-4b5d-8f8d-eca059ebda5d (project id `d2b552b1-ff9d-4b5d-8f8d-eca059ebda5d`). Use it for any UI or email change. Claude can read it with the `DesignSync` tool (`list_files` / `get_file`; run `/design-login` once to authorize). Start with `readme.md` (brand, voice, visual rules), then `tokens/{colors,typography,spacing}.css`, `components/{app,menu,preorder,email,marketing}/*` (each has a `.prompt.md`), and `ui_kits/menu-app/` (ordering flow) and `ui_kits/pizza-preorder/` (pre-order flow, #408). The readme ends with "Reconciliation notes" explaining each token or component decision. Its `github.md` records which repo files each screen was synced from.

The tokens mirror `app/assets/stylesheets/_shop.scss.erb` (app/Bootstrap variables), `application.scss` and `marketing.scss`. When you change a color, font or spacing value in the SCSS, update the design system too (and vice versa).

### Admin styles

`/admin` (ActiveAdmin) wears the design system too, and works on a phone.

- **Entry**: `app/assets/stylesheets/active_admin.scss` is the one Sprockets entry; it imports the partials in `app/assets/stylesheets/admin/`: `_tokens` (tokens), `_theme` (the look, all widths), `_mobile` (the phone shell) and one partial per page with its own styles (`_dashboard`, `_activity_feed`, `_spam`, `_cache`, `_misc`).
- **Tokens**: `admin/_tokens.scss` has the SCSS variables (`$purple`, `$ink-soft`, `$line`…) and publishes them as `--motzi-*` custom properties on `:root` (`--motzi-purple`, `-red`, `-cream`, `-ink`, `-ink-soft`, `-wheat`, `-line`, `-crust`, `-card`, `-tap`, `-radius`, `-radius-card`, `-font`, `-font-accent`). Other admin CSS and React islands read them with a fallback: `var(--motzi-purple, #352C63)`. Purple and red follow `$primary`/`$secondary` in `_shop.scss.erb`.
- **One breakpoint: 768px.** At or below it (`$phone`), `_mobile.scss` makes the page one column: a slim sticky bar (site title, the current section's name, a "Menu" button that opens the tabs as a drawer), filters collapsed above the content, tables as cards, 16px text, 44px controls. It is `@media screen` only, so the printed pickup list keeps the desktop table.
- **Viewport meta + script** come from `config/initializers/active_admin_mobile.rb` (ActiveAdmin emits no viewport tag of its own). The script is `app/javascript/entrypoints/admin_mobile.ts` (helpers in `app/javascript/lib/adminMobile.ts`, tests in `test/javascript/lib/adminMobile.test.ts`). It only adds buttons, classes and labels: the top bar and its drawer (`app/javascript/lib/adminNavDrawer.ts`, tests beside the others: it wraps `#tabs` and `#utility_nav` in `nav.am-drawer`, which is `display: contents` on a desktop; Credits/Advanced become show/hide rows in the drawer and tap-to-open dropdowns on a wide touch screen; Escape, a tap on the page behind, or tabbing out closes it), a toggle on each sidebar section ("Filters · on" when the URL has `q[...]`), and `data-label="<column header>"` on the cells of index tables and tables in panels.
- **Tables as cards**: a table with more than three columns gets `am-cards` and each row becomes a card on a phone (first cell is the title, the rest read "LABEL value", empty cells are hidden). Three columns or fewer stay a table (`am-plain`). To keep a wide table as a table, put `data-no-cards` on it or a wrapper; it then scrolls sideways inside its panel. Tables inside `#react-builder` and on the activity feed are left alone.
- **Utility links** (top right on a desktop, the bottom of the drawer on a phone) are built in `config/initializers/active_admin.rb` (`build_menu :utility_navigation`): the signed-in admin, Logout. The pizza kitchen is a main tab, "🍕 Pizza", right after Orders (`build_menu :default`).
- **Control sizes**: with a mouse, buttons, inputs and selects are compact (30px tall, 13–14px text; `am-btn` in `_theme.scss`). 44px tap targets are for phones (`_mobile.scss`) and wide touch screens (the `(pointer: coarse)` block at the end of `_theme.scss`) only.
- Red is for errors and real deletes only: Cancel, Clear and secondary actions are white with a purple border; Delete is a quiet red outline, set apart from Edit.

Quick reference:
- **App** (`/menu`, emails): Motzi Purple `#352C63` (headings, primary), Motzi Red `#D5482C` (secondary, credits, CTA in email), Cream `#FFEED6` page (`#FFECD6` in email), Ink `#2E2927` text, white card. Red is rationed to the one money action per screen. New in the design system (not yet in the SCSS): Ink Soft `#6B615B` for secondary text (use instead of `#999`, which fails contrast), Wheat `#F7E4C6` for selected/highlighted fills, Crust `#B8793A` for guest-chef/pre-order sections only, Line `#E9DCC6` hairlines, `--tap: 44px` minimum touch target. Raleway 400 body on new screens (300 fails contrast at small sizes), uppercase Raleway for section headers, Oswald 400 uppercase + `0.05rem` for buttons and prices, Oswald stamps for SOLD OUT / N LEFT. Single 680px white card on cream; small radii (2–4px controls, 6px cards); nearly flat shadows; the tilted −6° outlined "Currently Sold Out" sticker.
- **Marketing** (motzibread.com): dusty Purple `#5B4062`, Terracotta `#D3725F`, Brick `#A15745`, Warm Gray `#EDE9E1`; Mulish 300 body at 20px.
- **Voice**: warm "we" → "you", short playful microcopy ("3 left!", "We've got your order!"). Almost no icons: prefer words.

## PR Screenshots

PRs with visual changes should include screenshots in the PR description (not comments).

Take the shot, then attach it (full steps in the `pr-screenshots` skill):
```
bin/screenshot --device mobile /menu my-feature     # saves tmp/screenshots/my-feature.png
bin/screenshot --admin /admin/users admin-users
pr-screenshots tmp/screenshots/my-feature.png               # from the PR's worktree, or add --pr <N>
```

`pr-screenshots` uploads with GitHub's own attachments (`gh pr edit --attach`, gh 2.102+) and writes a captioned `## Screenshots` section in the PR body; nothing is pushed to the repo. For a comment, use `gh pr comment <N> --attach <file>`. Phone width by default; before/after for visual fixes.

Older PRs load their images from `refs/uploads/*`; never delete those refs. To get one back: `git fetch origin '+refs/uploads/*:refs/uploads/*'`, then `git show <sha>:<file>`.

## Deployment

Production is the **Railway** project `motzi` (Corridor workspace, environment `production`), serving https://motzibread.com through Cloudflare (proxied, SSL Full). Moved off Heroku on 2026-12-10 (#487).

- **`web`**: built from the `Dockerfile`; config in `.railway/railway.ts`. Puma runs Solid Queue inside it (`SOLID_QUEUE_IN_PUMA=1`), so there is no separate worker. The pre-deploy command `bin/rails release` migrates, bootstraps the Solid Queue tables and seeds; a failure there stops the deploy.
- **`Postgres`**: Railway Postgres 18, **not** Neon. No Redis — jobs, cache and ActionCable all run on it (Solid Queue, Solid Cache, Solid Cable). Its public TCP proxy (`RAILWAY_TCP_PROXY_DOMAIN:RAILWAY_TCP_PROXY_PORT` on the Postgres service) is how a laptop reaches it.
- **Deploys**: Railway auto-deploys `master` once CI passes ("Wait for CI"). Merging is deploying; there's no manual step. `railway deployment list --service web` shows recent deploys and their status.
- **Restart / roll back**: `railway redeploy --service web` re-runs the current deployment (a restart). To roll back, pick an earlier successful deployment in the Railway dashboard (web → Deployments → ⋯ → Rollback), or `git revert` the bad commit on `master` and let it deploy. The CLI has no rollback command. Migrations don't roll back with the code, so a rollback past one needs care.
- **Env vars** live on the Railway services (dashboard → service → Variables, or `railway variables --service web`), never in the repo. Reading them is fine; changing one redeploys the service.
- **Database access**: `bin/seed_local` (a copy of prod into the local `motzi` db). For a look at prod, `bin/prod-psql` (psql over the public proxy in a read-only session; it reads the credentials from `railway variables` and never prints them), e.g. `bin/prod-psql -c "select count(*) from orders"`.
- **Running code in production**: `railway ssh --service web -- <command>` runs inside the live container (like `heroku run`), e.g. `railway ssh --service web -- bin/rails runner 'puts Order.count'`. It needs an SSH key registered once (`railway ssh keys github`). `railway run <command>` is different: it runs **on your machine** with the service's env vars, and the web service's `DATABASE_URL` points at `postgres.railway.internal`, which only resolves inside Railway, so it can't reach the database.

**Host redirects** (`config/initializers/canonical_host.rb`):
- `CANONICAL_HOST=motzibread.com` is set on Railway's `web`: other hostnames (like the `*.up.railway.app` one) redirect to motzibread.com, but health checks (`/up`) and webhooks are still served.
- The retired Heroku app `motzibread` runs only `heroku-redirect/`, a dependency-free Node server (one Basic dyno, $7/mo) that redirects every request to motzibread.com: 301 for page loads, 308 for writes. Its README has the deploy steps (Platform API build from that folder, not the repo root). `bin/heroku-redirects` counts what it still redirects per day (people / bots / no UA), to know when to cancel it. Its Postgres was deleted 2026-12-14; a final dump is at `s3://motzi/archive/heroku/motzibread-final-2026-12-14.dump`. Keep its SendGrid add-on: it provisioned the SendGrid account, which Railway may still send through. Never treat Heroku as production again.
- **Visitor IPs**: motzibread.com is proxied by Cloudflare, so without help the app would see Railway's edge (CDN77, 152.233.x.x) as every client. `CloudflareClientIp` (first middleware) uses `CF-Connecting-IP` as the visitor address for `remote_ip`, rack-attack, Ahoy and error tracking.

## Analysis Replies (email ingress)

The nightly anomaly report emails have a `Reply-To` of `motzi-analysis-replies@thepuff.co` and a `Message-ID` of `analysis-{id}@motzibread.com` (`@motzibread.herokuapp.com` before the Railway move; both still match). A Cloudflare Email Worker (`cloudflare/workers/reply-ingress/`) receives replies, reads the analysis id from the `In-Reply-To` header, and POSTs them to `/reply_ingress` on Motzi, where they get stored as `AnalysisReply` records and fed into later prompts.

**Required env var on Railway `web`:** `REPLY_WEBHOOK_SECRET` (shared with the worker)

Generate a new one: `ruby -rsecurerandom -e 'puts SecureRandom.hex(32)'`

Set on Railway: dashboard → web → Variables (or `railway variable set REPLY_WEBHOOK_SECRET --stdin --service web` with the value on stdin; either redeploys the service)

Set on worker: `cd cloudflare/workers/reply-ingress && wrangler secret put REPLY_WEBHOOK_SECRET` (paste same value)

Worker deploy: `cd cloudflare/workers/reply-ingress && wrangler deploy`

## Outbound email (SendGrid + Cloudflare backup)

Transactional mail goes out over HTTPS, never SMTP: Railway blocks outbound SMTP below its Pro plan (every message timed out right after the cutover). `HttpsMailDelivery` (`lib/`, wired in `config/initializers/mail_failover.rb`) sends through SendGrid's v3 Web API (`SENDGRID_PASSWORD` is the `SG.` API key; `SENDGRID_USERNAME` only switches delivery on) and retries any message SendGrid refuses or can't be reached for through Cloudflare Email Sending's `send_raw` API (needs `CLOUDFLARE_EMAIL_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`), which takes the exact MIME message. Each failover is reported to error tracking as a warning. `MAIL_PRIMARY=cloudflare` swaps the order. The token is the account-owned Cloudflare API token "motzi email sending (Heroku backup SMTP)" with only Email Sending Write; roll it with `cf accounts tokens roll <id> --force`.

motzibread.com is onboarded to Email Sending (records on `cf-bounce.motzibread.com`, read-only in DNS). Inbound mail stays on Google Workspace (root MX). DMARC is `p=none` with reports in Cloudflare's DMARC Management (dash → motzibread.com → Email → DMARC Management); tighten to `quarantine` once reports show SendGrid, MailerLite, Google and Cloudflare all aligned.

## Marketing site words

The words on the marketing pages (the banner on every page, Home, Our Process, How It Works, Contact Us) are editable in **Admin → Marketing Site** (`app/admin/marketing_site.rb`). Each block and its original text live in `MarketingCopy` (`app/models/marketing_copy.rb`); the views call `copy(:key)`. Edits are stored in `Setting.marketing_copy` (versioned like every Setting) and show right away; a block that's empty or matches its original isn't stored, so the original in code keeps showing. To add an editable block, add it to `MarketingCopy::BLOCKS` and use `copy(:key)` in the view. Markdown is rendered with raw HTML escaped; links leaving the site open in a new tab.

## Contact form

Marketing-site contact form (`/contact`) emails the bakery via `ContactMailer`.
Submissions are stored in `contact_messages` and triaged at `/admin/contact_messages`.

**Optional env var on Railway `web`:** `CONTACT_INBOX` — destination inbox (defaults to
`info@motzibread.com` if unset).
Spam controls: honeypot field + rack-attack throttle (5/hr/IP on POST /contact).

## Marketing site editor (#544)

Admins edit the marketing pages on the page itself: **Edit page** (bottom left, admins only) makes the words editable where they are and puts Move up / Move down / Remove on each section and "Add a section here" between them. Admin → Marketing Site adds and hides pages, lists every save with **Put back**, and still has #541's boxes.

- **`MarketingPage`** (`marketing_pages`): a page is a list of sections (`sections` jsonb): `builtin` (a piece of one of the four original pages, a partial in `app/views/marketing_sections/builtin/`), `hero`, `text`, `photo`, `button`. The built-in pages have no row until someone changes their layout or hides them, so an untouched page renders exactly as the code has it. Added pages are served by `PagesController` from a last, constrained `/:slug` route. A new page is on the site as soon as it's added; **Hide** makes it a 404 for everyone but admins.
- **Words** of the original blocks stay in `Setting.marketing_copy` (`MarketingCopy`); the words of added sections are in the page row. Both are markdown. For admins `copy(:key)` wraps a block in an element with `data-copy-key`/`data-copy-kind`; visitors get the same HTML as before.
- **Empty means blank**: an emptied block is stored as `""` and shows nothing on the site. Only text equal to the original is dropped from storage. **Put back the original** (a button under each edited box in admin; **Original** in the editor's bar) is how the first words come back (`MarketingCopy.reset!`).
- **Locked**: the contact form (`MarketingPage::LOCKED_SECTIONS`) can be moved within its page but not removed: the editor shows no Remove on it, and `layout=` puts it back if a save leaves it out. The banner is in the layout, not a section, so it can't be removed or moved either; its words can be edited. An emptied banner line isn't rendered, and with both lines empty the whole `.marketing-announcement` strip is gone (admins still get the pieces with `ms-blank`, shown only while editing, so words can go back in).
- **Editor**: `app/javascript/entrypoints/marketing_editor.ts` (plain DOM, contenteditable, no editor library), `lib/marketingMarkdown.ts` turns what was typed back into markdown, saves go to `MarketingPagesController`. Photos are Active Storage attachments on the page (`photos`).
- **History**: PaperTrail versions of `MarketingPage` rows and of the `marketing_copy` setting, one row per piece saved; `MarketingHistory` lists them and puts one back.
- **Always UTF-8**: everything stored here goes through `MarketingCopy.utf8` (force UTF-8, scrub): a binary string written from a `rails runner` once 500'd every marketing page. Do the same for any new text you store for these pages.

## Requests for Kyle (#544)

Admins and pizza chefs get an **Ask Kyle** button on the marketing pages, `/menu`, `/admin` and the pizza kitchen (`shared/_ask_kyle.html.erb`, `app/javascript/lib/askKyle.ts`, adapted from Kyle's feedback skill). They tap things to pin them or circle a spot, write what should change, and Send. Requests are `ChangeRequest` rows (the picture of the marks is an Active Storage attachment); a chef sees only their own, admins see all. Kyle answers in Advanced → Requests for Kyle, and the reply shows under the request on the page.

**Email**: each new request is also emailed to Kyle (`ChangeRequestMailer`, `deliver_later`): the note, the page link, and the picture attached. It goes to `User.kyle.email` alone (never `email_list`); with no Kyle user nothing is sent and the request is still stored.

For a coding agent:

```
bin/change-requests                              # open requests in production (railway ssh)
bin/change-requests show ID                      # one in full; picture saved to tmp/change_requests/ID.jpg
bin/change-requests reply ID "What changed" --pr 545     # or --issue 544, or a full GitHub link
bin/change-requests reply ID "Why not" wontfix   # status: done (default), wontfix, open
bin/change-requests --local ...                  # the local dev database
```

**Every request closed as done must link the PR or GitHub issue that resolved it.** `reply` refuses `done` without `--pr` or `--issue` (so does the rake task and `ChangeRequest#reply!(require_link: true)`); the link is stored in `resolved_by_url` and shown under the reply on the page and in the admin list. `wontfix` and `open` (a question back) need no link.

Look at the picture before acting (pen marks exist only there; it is the marks on white, so open the request's link at its viewport size to see what's under them). Reply only once the change is live.

## Dev Shortcuts

- **Admin login** (dev only): `GET /dev/login_as_admin` — signs in as admin, no password. Useful for Playwright.

## Error tracking

We run a self-hosted error tracker (replaced Sentry). Errors land in the
`error_events` table. Server-side capture is via a `Rails.error.subscribe`
hook in `config/initializers/error_tracking.rb`; the browser reporter lives
at `app/javascript/lib/errorReporter.ts` and POSTs to `/error_events`.

Admin UI: `/admin/error_events`. Detail pages also expose `.txt` (LLM-ready
prompt) and `.json` (structured) formats. To paste an error into an LLM:

```
curl -s -b cookies.txt https://motzibread.com/admin/error_events/<id>.txt | pbcopy
```

CSRF: `ApplicationController` calls `skip_before_action :verify_authenticity_token`
globally, so the JS reporter does not need to thread `X-CSRF-Token`. It still
forwards a token if a `csrf-token` meta tag is present.

`/admin` is the exception: every ActiveAdmin controller and `Admin::ErrorEventsController`
turn the check back on (`config/initializers/active_admin.rb`), and a missing token is a 422.
Admin forms, `button_to` and `data-method` links carry the token already. A hand-written
`<form>` in Arbre needs a hidden `authenticity_token` (`form_authenticity_token`), and a React
island mounted in admin must call `installCsrfHeader(axios)` (`app/javascript/lib/csrf.ts`) in
its entrypoint. `test/integration/admin_csrf_test.rb` fails if an admin controller skips it.

To report a handled exception from a service or job, call
`Rails.error.report(exception, handled: true, severity: :warning, context: {...})`.
The subscriber will persist it (severity `:info` is skipped).

**Regression tests for production errors:** before fixing an error event, write a
failing test that reproduces it and cite the event in a comment or test name as
`error_events #<id>` (several: `error_events #2048, #2214`). Resolve the event
in admin only after that test lands. `railway ssh --service web -- bin/rails error_events:untested`
lists resolved errors from the last 90 days that no test cites (`RegressionTestIndex`;
test files ship in the Docker image, so it reads the deployed release's tests). Use
`railway ssh`, not `railway run`: the task needs the production database and the
deployed tests, and `railway run` runs locally (see Deployment). Each error event's
release is `RAILWAY_GIT_COMMIT_SHA` (falls back to `GIT_COMMIT`, then `RAILWAY_DEPLOYMENT_ID`).

## Uptime monitoring

`UptimeCheckJob` (every 5 min via `config/recurring.yml`) probes `/menu.json` and
the admin on a usage-weighted schedule (`UptimeSchedule`), recording to
`uptime_checks` (90-day retention). Two consecutive failures report one
`UptimeCheck::OutageError` to error tracking. Surfaced in `/admin/activity_feed`
(grid column + chart line + feed text) and `/admin/uptime_checks`.

**Env vars on Railway `web`:** `UPTIME_PROBE_URL` (optional override; defaults to the
public site, `CANONICAL_HOST`) and `UPTIME_PROBE_TOKEN` — when set, the admin probe hits the
token-guarded `/health/admin?token=…` (server-side subchecks: menu, orders,
error_events, queue staleness; 404 without the token) instead of plain `/admin`.
Generate/set like `REPLY_WEBHOOK_SECRET` above.

## Logs (log drain)

Production logs go to a Cloudflare Worker at `logs.thepuff.co` (`cloudflare/workers/log-drain/`), which stores them in the R2 bucket `thepuff-logs` for **30 days** (bucket lifecycle rule). Production logs at `info`; set `RAILS_LOG_LEVEL=debug` on Railway's `web` temporarily for SQL-level detail (changing a variable redeploys).

```
bin/prod-logs --since 6h                  # 30m, 6h, 2d, or an ISO time
bin/prod-logs --since 2d -q "status=5"    # filter (case-insensitive)
railway logs --service web --since 1h     # Railway's own view: stdout, incl. Puma
railway logs --service web --http --status ">=500" --lines 50   # Railway's edge request log
```

`bin/prod-logs` reads `LOG_DRAIN_URL`/`LOG_DRAIN_READ_TOKEN` from your env or from `railway variables --service web`, and falls back to `railway logs` without them. `LogDrain.fetch(since:)` reads the drain from Ruby; `CaptureDynoMetricsJob` uses it. Both tokens (`DRAIN_TOKEN` to write, `READ_TOKEN` to read) are worker secrets; see the worker's README to rotate them.

How logs get there:
- **Railway** (no log drain feature): the app ships its own Rails log. `LogShipper` (`lib/log_shipper.rb`) tees the production logger's stdout lines into a bounded queue (10k lines; drops and counts when full) and a background thread POSTs batches (500 lines or every 2s) as JSON to `/motzi/ingest` with `Authorization: Bearer <DRAIN_TOKEN>`. Stdout is unchanged, so Railway's own log view still works. Lines read back as `app[web]: …` (Heroku's are `app[web.1]: …`). Only Rails logger output is shipped, not Puma's own stdout.
- **Heroku (retired, redirect only):** its logplex drain still POSTs to `/motzi/drain` (the drain URL carries `DRAIN_TOKEN` as basic auth), so `heroku[...]` lines and `web.1` redirects still show up. They are not production traffic.

**Env vars:** read with `LOG_DRAIN_URL` (`https://logs.thepuff.co/motzi`) and `LOG_DRAIN_READ_TOKEN`. Railway also needs `LOG_SHIP_URL` (same URL) and `LOG_SHIP_TOKEN` (the worker's `DRAIN_TOKEN`); optional `LOG_SHIP_PROCESS` (default `web`). The shipper never runs when `DYNO` is set (Heroku).

## Email log archive

`ahoy_messages` (one row per email sent) keeps the last 12 months in Postgres. On the 2nd of each month `ArchiveEmailMessagesJob` moves older rows into one Parquet file per year, `s3://motzi/archive/ahoy_messages/<year>.parquet` (private; Parquet is ~30x smaller). Admin loads those files on demand and queries them with DuckDB: "Archived emails" panels on user and menu pages, and Advanced → Email archive for search. `EmailArchive` has the details. The click-tracking token isn't archived, so links in emails over a year old stop redirecting.

- **DuckDB is optional**: `gem "duckdb"` is in the `email_archive` Gemfile group and compiles against libduckdb. Mac: `brew install duckdb`, then `bundle config set --local build.duckdb "--with-duckdb-include=/opt/homebrew/opt/duckdb/include --with-duckdb-lib=/opt/homebrew/opt/duckdb/lib"` and `bundle install`. The Dockerfile and CI install a checksum-pinned libduckdb; bump version + checksums together with the gem. Where libduckdb can't be built, skip the group (`BUNDLE_WITHOUT=development:test:email_archive`); there `EmailArchive.available?` is false and nothing is archived.
- Development and test use a local folder (`tmp/email_archive_store`), never S3.
- The anomaly eval only replays weeks whose email log is still in Postgres (the week and the 4 before it newer than the cutoff); `rake ai:eval` prints the weeks it skips.

## Database backups

`CaptureDbBackupJob` runs nightly at 3:07am ET: `DbBackup` runs `pg_dump -Fc` of `DATABASE_URL` and uploads it to the private `s3://motzi/backups/postgres/<YYYY-MM-DD>.dump` (checked by size), then keeps the 14 newest dumps plus the earliest of each of the 12 newest months. On Railway the Dockerfile installs `postgresql-client-18` for it. A failure goes to error tracking and emails Kyle (`BackupAlertMailer`). To restore: `aws s3 cp s3://motzi/backups/postgres/<date>.dump .`, then `pg_restore --clean --if-exists --no-owner --no-acl -d <database url> <date>.dump` (use `-l` first to list its contents; restore into a scratch database before touching production).

## Memory monitoring

Two sources share the `dyno_metrics` table (`source` column), shown together as "App Memory" in `/admin/activity_feed` and the anomaly feed. Rows are kept 90 days (`TrimAnalyticsJob`).

- **In-process (any host)**: `SampleProcessMemoryJob` (every 10 min) records the RSS of the process tree that runs Solid Queue (`ProcessMemory`: `/proc/<pid>/status` on Linux, `ps` on macOS). On Railway that's Puma with the jobs inside it (`SOLID_QUEUE_IN_PUMA`); rows from before the move measured Heroku's worker dyno only. Each row stores the warning line it was judged against and the process boot time, so a changed boot time marks a restart (deploys cause most of them). When RSS stays above `MEMORY_WARN_MB` (default 1024) for `MEMORY_WARN_SAMPLES` samples in a row (default 3, so ~30 min), it reports one `SampleProcessMemoryJob::HighMemory` warning per episode to error tracking. Railway has no hard memory limit, so this line is ours to tune: set both env vars on the service.
- **Heroku log metrics (history only)**: before the Railway move, `CaptureDynoMetricsJob` read Heroku's log-runtime-metrics for every dyno. It only runs where `DYNO` is set, so on Railway it skips itself; its old rows (with R14/R15 counts) stay readable. When reading them: R14 was a **soft** warning (the dyno went past its 512MB quota into swap, routine for the worker) and was never an incident; only R15 (dyno killed) was.

## MCP Notes

- **github**: Set `GITHUB_TOKEN=$(gh auth token)` in `.env` to enable GitHub MCP.
- **postgres**: MCP connects to `postgres://localhost/motzi` (local dev DB).
- **context7**: No auth needed — provides live Rails, React, Stripe docs.

## Worktrees

Feature work uses git worktrees in `.claude/worktrees/<name>`. Remove the worktree when its PR merges. When setting up a worktree:

- **Symlink `.env`**: `ln -s ../../../.env .env` in `.claude/worktrees/<name>` (worktrees don't get untracked files)
- **JS deps**: run `bun install` first. `bin/rails test` builds the JS with Vite before forking, and without `node_modules` it stalls instead of failing
- **Bundler lockfile**: use `BUNDLE_GEMFILE=$PWD/Gemfile bundle lock --update` so bundler writes to the worktree, not the main repo
- **Tests**: automatic. In a worktree, `bin/rails`/`bin/rake` disable Spring and the test DB defaults to `motzi_test_<worktree dir>` (`lib/worktree_env.rb`; `TEST_DATABASE` still overrides). Run `bin/rails db:test:prepare` once, then `bin/rails test`. Concurrent runs on the same test DB wait for each other (`test/support/test_db_lock.rb`) and print "Another test run is using …"; that's expected, not a hang.

## Session Start

At the start of each conversation, launch the `prod-status` skill as a background agent to check for operational issues. Report findings before diving into work.

## Issues

We track work in GitHub Issues (`gh issue list`). Use GH issues for feature specs and planning — don't store design docs in the repo. When wrapping up a conversation or between tasks, feel free to suggest an open issue that might be worth tackling next.

## Pull Requests

- Always reference a GitHub issue if one exists (e.g., "Refs #123" or "Closes #123")
- If the PR completes an issue (or is on its way to), include `Closes #123` in the PR body so the issue auto-closes when the PR lands
- **What's New entry**: if staff, pizza chefs or members would notice the change, the PR adds its entry to `config/whats_new.yml` (see "What's New" under Conventions) before it merges, with `prs:` set once the PR number exists. No separate follow-up PR.

## Before commit

- Run the Rails tests (they're fast) & fix any errors
- If you changed email templates or mailer styles, run the visual tests too

## After push

- Check CI in the background after pushing: `gh pr checks --watch --fail-fast` (on a PR branch; exits non-zero if any check fails). Don't pipe it through `tail`/`head`, which replaces its exit status, and don't filter runs by `status != "completed"`, which silently skips a run that already failed. If anything fails, investigate and fix.
