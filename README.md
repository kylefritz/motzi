# Motzi ![](https://github.com/kylefritz/motzi/workflows/ci/badge.svg)

Neighborhood bakery's CSA site

## Development

Requires Postgres and mise (manages Ruby/Bun). Add to `.env`:

```
AWS_ACCESS_KEY_ID=...
AWS_SECRET_ACCESS_KEY=...
STRIPE_PUBLISHABLE_KEY=...
```

Real data from prod: `bin/seed_local` (dumps Railway Postgres into the local `motzi` db; needs `railway login` and `brew install postgresql@18`)

To also download item images from S3 (requires AWS credentials):

```
bin/seed_local --images
```

Start everything: `bin/dev`

Background jobs use Solid Queue. Run workers with:

```
bin/jobs start
```

Mission Control Jobs UI is mounted at `/jobs` (admin access required).

## JavaScript / TypeScript

Run tests:

```
bun run test
```

Typecheck app code (default gate):

```
bun run typecheck
```

Typecheck tests too (stricter, may expose legacy test typings):

```
bun run typecheck:test
```

Note: React `act(...)` warnings can still appear during `bun run test`; those are runtime test warnings, not TypeScript failures.

### Data

Fixtures: `rails db:fixtures:load`. For a copy of production data, use `bin/seed_local`.

### Emails

Visit `/letter_opener` to see emails sent locally.

### Spam users

```
User.find(SqlQuery.new(:spam_user_ids).execute.pluck("id")).each {|u| u.destroy!}
```

## Production (Railway)

Production runs on [Railway](https://railway.com), project `motzi`, at https://motzibread.com (Cloudflare in front). Railway auto-deploys `master` once CI passes.

| Service | What |
|---------|------|
| `web` | The `Dockerfile`; Puma with Solid Queue inside it (`SOLID_QUEUE_IN_PUMA=1`). The pre-deploy command `bin/rails release` migrates and seeds. Config in `.railway/railway.ts`. |
| `Postgres` | Railway Postgres 18 (database, jobs, cache and ActionCable) |

No Redis: jobs, cache and ActionCable run on Postgres (Solid Queue, Solid Cache, Solid Cable). Environment variables live on the Railway services (dashboard or `railway variables`), not in the repo. Deploys, rollbacks, logs and database access are in `CLAUDE.md` under Deployment.

The old Heroku app `motzibread` is retired: it only redirects motzibread.herokuapp.com links to motzibread.com with a tiny Node app in `heroku-redirect/` (no database).

### Recurring jobs

All recurring jobs run via Solid Queue (`config/recurring.yml`):

| Job | Frequency |
|-----|-----------|
| `SendDayOfReminderJob` | Hourly at :05 |
| `SendHaventOrderedReminderJob` | Hourly at :15 |
| `UptimeCheckJob` | Every 5 minutes |
| `SampleProcessMemoryJob` | Every 10 minutes (:01, :11, …) |
| `CaptureDynoMetricsJob` | Twice an hour (:03, :33), Heroku only |
| `AnalyzeAnomaliesJob` | Daily at 9:21pm ET |
| `clear_solid_queue_finished_jobs` | Daily at 4:15am ET |
| `TrimAnalyticsJob` | Daily at 4:30am ET |
| `CaptureDbBackupJob` | Daily at 3:07am ET (pg_dump → S3) |

### Email

SendGrid via `SENDGRID_USERNAME` / `SENDGRID_PASSWORD`.
