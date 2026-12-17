---
name: production-ops
description: Reference for Motzi's production plumbing on Railway - logs (log drain, LogShipper, bin/prod-logs), outbound email (Cloudflare, Resend and SendGrid APIs with failover), analysis-reply ingress, uptime checks, memory monitoring, nightly database backups and restore, and the email log archive (Parquet + DuckDB). Use when reading production logs, rotating or setting one of these env vars or worker secrets, debugging mail delivery, a backup, an uptime outage, a HighMemory warning or the email archive, or changing LogShipper, HttpsMailDelivery, DbBackup, UptimeCheckJob, SampleProcessMemoryJob or EmailArchive.
---

# Production ops reference

Deploys, env vars, `bin/prod-psql` and `railway ssh` are in CLAUDE.md under Deployment. Changing a
Railway variable redeploys the service. Never print a secret.

## Logs (log drain)

Production logs go to a Cloudflare Worker at `logs.thepuff.co` (`cloudflare/workers/log-drain/`,
its README has setup and token rotation), which stores them in the R2 bucket `thepuff-logs` for
**30 days** (bucket lifecycle rule). Production logs at `info`; set `RAILS_LOG_LEVEL=debug` on
Railway's `web` temporarily for SQL-level detail.

```
bin/prod-logs --since 6h                       # 30m, 6h, 2d, or an ISO time
bin/prod-logs --since 2d -q "Completed 5"      # 5xx responses (case-insensitive substring)
railway logs --service web --since 1h          # Railway's own view: stdout, incl. Puma
railway logs --service web --http --status ">=500" --lines 50   # Railway's edge request log
```

Rails lines use `Logger::Formatter` with the request id tag, so a request ends in a line like
`I, [<time> #<pid>]  INFO -- : [<request id>] Completed 500 Internal Server Error in 12ms`; filter on
`Completed 5`, not `status=` (only the Heroku redirect app logs `status=`).

`bin/prod-logs` reads `LOG_DRAIN_URL`/`LOG_DRAIN_READ_TOKEN` from your env or from
`railway variables --service web`, and falls back to `railway logs` without them.

How logs get there:
- **Railway** (no log drain feature): the app ships its own Rails log. `LogShipper`
  (`lib/log_shipper.rb`) tees the production logger's stdout lines into a bounded queue (10k lines;
  drops and counts when full) and a background thread POSTs batches (500 lines or every 2s) as JSON
  to `/motzi/ingest` with `Authorization: Bearer <DRAIN_TOKEN>`. Stdout is unchanged, so Railway's
  own log view still works. Lines read back as `app[web]: …`. Only Rails logger output is shipped,
  not Puma's own stdout.
- **Heroku (retired, redirect only):** its logplex drain still POSTs to `/motzi/drain`, so
  `heroku[...]` lines and `app[web.1]` redirect lines show up. They are not production traffic;
  `bin/heroku-redirects` counts them.

**Env vars on `web`:** `LOG_SHIP_URL` (`https://logs.thepuff.co/motzi`) and `LOG_SHIP_TOKEN` (the
worker's `DRAIN_TOKEN`) turn the shipper on; optional `LOG_SHIP_PROCESS` (default `web`). The shipper
never runs when `DYNO` is set (Heroku). Reads use `LOG_DRAIN_URL` (same URL) and
`LOG_DRAIN_READ_TOKEN` (the worker's `READ_TOKEN`).

## Outbound email (Cloudflare first, Resend and SendGrid as backups)

Transactional mail goes out over HTTPS, never SMTP: Railway blocks outbound SMTP below its Pro plan.
`HttpsMailDelivery` (`lib/`, wired in `config/initializers/mail_failover.rb`) has three providers,
each on only when its key is set on Railway's `web`:

- **Cloudflare Email Sending** `send_raw` (`CLOUDFLARE_EMAIL_TOKEN` + `CLOUDFLARE_ACCOUNT_ID`), which
  takes the exact MIME message. The token is the account-owned Cloudflare API token "motzi email
  sending (Heroku backup SMTP)" with only Email Sending Write; roll it with
  `cf accounts tokens roll <id> --force`. It throttles with a 429 at its sending quota.
- **Resend** `/emails` (`RESEND_API_KEY`, `re_…`), for a Resend account with motzibread.com verified.
- **SendGrid** v3 Web API (`SENDGRID_PASSWORD`, the `SG.` key). The account was provisioned by the
  Heroku add-on on `motzibread` (user `heroku_acct_…`, free plan), so it goes away with that app:
  unset `SENDGRID_PASSWORD` before cancelling Heroku (#592).

`MAIL_PRIMARY` (`cloudflare` in production; `sendgrid`, `cloudflare` or `resend`) goes first. If it
refuses a message or can't be reached, the other configured providers are tried once each in
`BACKUP_ORDER`: Resend, Cloudflare, SendGrid. Each failover is reported to error tracking as a
warning, and `Ahoy::Message#provider` records which one sent it. Production delivers only when at
least one is configured (`HttpsMailDelivery.any_provider?`).

A **suppressed recipient** (Cloudflare code 10205: the address bounced or marked us as spam) is
not a failover: for a one-address message nothing is sent, a warning is logged ("skipped
suppressed recipient"), the Ahoy message's provider is `suppressed`, and `User.mail_suppressed!`
turns off that member's weekly menu and reminder emails with a system comment on their admin
page. A message to several addresses still fails over (Cloudflare doesn't say which one it
refused). Find them with `Ahoy::Message.where(provider: "suppressed")`.

motzibread.com is onboarded to Email Sending (records on `cf-bounce.motzibread.com`, read-only in
DNS). Inbound mail stays on Google Workspace (root MX). DMARC is `p=none` with reports in
Cloudflare's DMARC Management (dash → motzibread.com → Email → DMARC Management); tighten to
`quarantine` once reports show SendGrid, MailerLite, Google and Cloudflare all aligned.

Mail to Kyle (anomaly report, backup alert, feedback, change requests) goes through `OpsMailer` to
`OpsMailer.kyle_email`; with no Kyle user nothing is sent.

## Analysis replies (email ingress)

The nightly anomaly report emails have a `Reply-To` of `motzi-analysis-replies@thepuff.co` and a
`Message-ID` of `analysis-{id}@motzibread.com` (`@motzibread.herokuapp.com` before the Railway move;
both still match). A Cloudflare Email Worker (`cloudflare/workers/reply-ingress/`) receives replies,
reads the analysis id from the `In-Reply-To` header, and POSTs them to `/reply_ingress` on Motzi,
where they get stored as `AnalysisReply` records and fed into later prompts.

`REPLY_WEBHOOK_SECRET` is shared by Railway's `web` and the worker. To rotate: generate one with
`ruby -rsecurerandom -e 'puts SecureRandom.hex(32)'`; set it on Railway (dashboard → web →
Variables, or `railway variable set REPLY_WEBHOOK_SECRET --stdin --service web` with the value on
stdin); then `cd cloudflare/workers/reply-ingress && wrangler secret put REPLY_WEBHOOK_SECRET`.
Worker deploy: `cd cloudflare/workers/reply-ingress && wrangler deploy`.

## Uptime monitoring

`UptimeCheckJob` (every 5 min via `config/recurring.yml`) probes `/menu.json` and the admin on a
usage-weighted schedule (`UptimeSchedule`), recording to `uptime_checks` (90-day retention). Two
consecutive failures report one `UptimeCheck::OutageError` to error tracking. Surfaced in
`/admin/activity_feed` (grid column + chart line + feed text) and `/admin/uptime_checks`.

Env vars on `web`: `UPTIME_PROBE_URL` (optional; defaults to the public site, `CANONICAL_HOST`) and
`UPTIME_PROBE_TOKEN`. With the token set, the admin probe hits the token-guarded
`/health/admin?token=…` (server-side subchecks: menu, orders, error_events, queue staleness; 404
without the token) instead of plain `/admin`. Generate and set it like `REPLY_WEBHOOK_SECRET`.

## Memory monitoring

`SampleProcessMemoryJob` (every 10 min) records the RSS of the process tree that runs Solid Queue
(`ProcessMemory`: `/proc/<pid>/status` on Linux, `ps` on macOS) in `dyno_metrics`
(`source = 'process'`), shown as "App Memory" in `/admin/activity_feed` and the anomaly feed. Rows
are kept 90 days (`TrimAnalyticsJob`). On Railway that's Puma with the jobs inside it
(`SOLID_QUEUE_IN_PUMA`). Each row stores the warning line it was judged against and the process boot
time, so a changed boot time marks a restart (deploys cause most of them). When RSS stays above
`MEMORY_WARN_MB` (default 1024) for `MEMORY_WARN_SAMPLES` samples in a row (default 3, so ~30 min),
it reports one `SampleProcessMemoryJob::HighMemory` warning per episode to error tracking:

```
bin/prod-psql -c "select id, left(message, 120), occurred_at from error_events where error_class = 'SampleProcessMemoryJob::HighMemory' order by id desc limit 10"
```

Railway has no hard memory limit, so this line is ours to tune: set both env vars on the service.

Older `dyno_metrics` rows (`source = 'heroku_log'`) came from Heroku's log-runtime-metrics before the
Railway move and stay for history. When reading them: R14 was a **soft** warning (past the 512MB
quota into swap, routine for the old worker dyno) and never an incident; only R15 (dyno killed) was.

## Database backups

`CaptureDbBackupJob` runs nightly at 3:07am ET (production only; `DbBackup` refuses to run elsewhere
unless `DB_BACKUP_ALLOW=1`): `pg_dump -Fc` of `DATABASE_URL`, uploaded to the private
`s3://motzi/backups/postgres/<YYYY-MM-DD>.dump` (checked by size), then keeps the 14 newest dumps
plus the earliest of each of the 12 newest months. The Dockerfile installs `postgresql-client-18`
for it. A failure goes to error tracking and emails Kyle (`BackupAlertMailer`). To restore:
`aws s3 cp s3://motzi/backups/postgres/<date>.dump .`, then
`pg_restore --clean --if-exists --no-owner --no-acl -d <database url> <date>.dump` (use `-l` first to
list its contents; restore into a scratch database before touching production).

## Email log archive

`ahoy_messages` (one row per email sent) keeps the last 12 months in Postgres. On the 2nd of each
month `ArchiveEmailMessagesJob` moves older rows into one Parquet file per year,
`s3://motzi/archive/ahoy_messages/<year>.parquet` (private; Parquet is ~30x smaller). Admin loads
those files on demand and queries them with DuckDB: "Archived emails" panels on user and menu pages,
and Advanced → Email archive for search. `EmailArchive` has the details. The click-tracking token
isn't archived, so links in emails over a year old stop redirecting.

- **DuckDB is optional**: `gem "duckdb"` is in the `email_archive` Gemfile group and compiles against
  libduckdb. Mac: `brew install duckdb`, then
  `bundle config set --local build.duckdb "--with-duckdb-include=/opt/homebrew/opt/duckdb/include --with-duckdb-lib=/opt/homebrew/opt/duckdb/lib"`
  and `bundle install`. The Dockerfile and CI install a checksum-pinned libduckdb; bump version +
  checksums together with the gem. Where libduckdb can't be built, skip the group
  (`BUNDLE_WITHOUT=development:test:email_archive`); there `EmailArchive.available?` is false and
  nothing is archived.
- Development and test use a local folder (`tmp/email_archive_store`), never S3.
