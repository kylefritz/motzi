---
name: prod-status
description: Review production (Railway) logs, deploys, error events and failed jobs for motzibread.com to surface operational issues (memory pressure, service failures, job errors, elevated error rates). Use this at the start of every conversation as instructed in CLAUDE.md, and whenever the user asks about app health, production errors, deploys, or Railway status.
---

# Production Status Check

Check recent production logs and surface operational issues so the user knows about problems before diving into work.

Production is the Railway project `motzi`: service `web` (Puma with Solid Queue inside it) and service `Postgres`. The old Heroku app `motzibread` is retired and only redirects to motzibread.com; never treat it as production. **This check is read-only**: no `railway variable set`, `railway redeploy`, `railway up`, or writes to the database.

## How to run

Run it in the background so it doesn't block the conversation. Start with the last few hours from the log drain:

```bash
bin/prod-logs --since 6h
```

It reaches the network (`logs.thepuff.co`, and `railway variables --service web` for the token unless `LOG_DRAIN_READ_TOKEN` is set).

The log drain keeps **30 days** of production logs. Use it to look further back or narrow down:

```bash
bin/prod-logs --since 2d -q "Completed 5"         # 5xx responses, last 2 days
bin/prod-logs --since 2026-10-19T20:00Z --until 2026-10-19T21:00Z   # one hour
```

`--since` takes `30m`, `6h`, `2d` or an ISO time; `-q` keeps lines containing the text (case-insensitive). Railway's lines read `<time> app[web]: <Rails log line>`. The drain also still receives the retired Heroku app's lines (`heroku[...]`, `app[web.1]`, R14/`sample#memory_*`): those are the redirect-only dyno, not production, so skip them. If the drain isn't configured, the script falls back to `railway logs` and says so on stderr.

Railway's own views (they include Puma's stdout, which the drain doesn't get):

```bash
railway logs --service web --since 1h                          # app stdout
railway logs --service web --http --status ">=500" --lines 50  # edge request log: 5xx
railway logs --service web --http --filter "@totalDuration:>5000" --lines 50   # slow requests
railway deployment list --service web                          # recent deploys and status
railway logs --service web --build <deployment id> --lines 100 # build log of one deploy
```

`railway logs --service web` with no `--since`/`--lines` streams forever: always pass one in a background check.

Production logs at `info` (no SQL). If a problem needs SQL-level detail, suggest setting `RAILS_LOG_LEVEL=debug` on `web` temporarily (that redeploys; it's Kyle's call, not part of this check).

## What to scan for

Focus on problems — don't report things that are working normally.

### Memory pressure
- **`SampleProcessMemoryJob::HighMemory`** — memory stayed above the warning line (`MEMORY_WARN_MB`) for several samples in a row. It goes to error tracking, so query error_events rather than grepping logs (worth a Warning if any are recent):
  `bin/prod-psql -c "select id, left(message, 120), occurred_at from error_events where error_class = 'SampleProcessMemoryJob::HighMemory' and occurred_at > now() - interval '7 days' order by id desc"`
- **Restarts** — a new process boot time without a matching deploy in `railway deployment list` means the container restarted on its own (crash or OOM). Flag it.
- Railway has no hard memory quota like Heroku's 512MB. R14/R15 belong to the retired Heroku app; ignore them.

### Request errors
- **5xx** — `Completed 5xx` lines in the drain, or `railway logs --http --status ">=500"`.
- **Slow requests** — anything over 5 seconds.

### Application errors and stacktraces
- **Stacktraces** — look for lines with Ruby backtraces (`app/...`, `lib/...`, `from /rails/...`). When you find one, include the exception class, message, and the first few app-level frames so the user can pinpoint the source.
- Ruby exceptions (`NoMethodError`, `ArgumentError`, `RuntimeError`, etc.), `ActionView::Template::Error`, `ActiveRecord` errors.
- **Job failures** — SolidQueue job errors, `perform` exceptions, retry exhaustion.
- **Ignore noise**: rate-limiting messages are normal — skip them.

### Infrastructure events
- Failed or crashed deploys in `railway deployment list` (`FAILED`, `CRASHED`), and pre-deploy (`bin/rails release`) errors.

### Error tracker and jobs (database)
Errors are captured in the self-hosted `error_events` table (it replaced Sentry), and failed jobs stay in Solid Queue. Both are more reliable than grepping logs for them. `bin/prod-psql` connects to Railway Postgres over its public proxy in a **read-only** session (credentials come from `railway variables` and are never printed):

```bash
bin/prod-psql -c "select id, error_class, left(message, 80) as message, occurred_at from error_events where resolved_at is null and occurred_at > now() - interval '24 hours' order by id desc limit 20"
bin/prod-psql -c "select j.class_name, left(fe.error, 80) as error, fe.created_at from solid_queue_failed_executions fe join solid_queue_jobs j on j.id = fe.job_id where fe.created_at > now() - interval '24 hours' order by fe.created_at desc limit 20"
```

Link anything new as `https://motzibread.com/admin/error_events/<id>` (the `.txt` format there is LLM-ready). Failed and stuck jobs are also visible at `/jobs`.

## How to report

Keep it concise. If issues are found:

```
Prod status: 3 unresolved errors in 24h (NoMethodError in OrdersController, error_events #2301), web restarted at 14:02 with no deploy
```

If everything looks healthy:

```
Prod status: all clear — last deploy 2h ago succeeded, web at ~420MB, no errors.
```

## Also check

After reviewing logs, also run `gh issue list` to surface any open GitHub issues. Include a one-line summary of any issues that look relevant or urgent in your report.

## Context

`SampleProcessMemoryJob` (every 10 minutes) records the web process's memory in the `dyno_metrics` table (`source = 'process'`), shown as "App Memory" in `/admin/activity_feed`. Older rows from Heroku's log metrics stay there for history. This skill supplements that with broader log analysis — it catches errors and events that the job doesn't track.
