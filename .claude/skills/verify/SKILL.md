---
name: verify
description: Drive Motzi's running dev server end-to-end to verify changes — login shortcuts, order flows, admin, jobs, emails
---

# Verifying Motzi changes at runtime

## Handle

- `bin/dev` runs foreman (`Procfile.dev`): Rails web + Vite dev server (`bin/vite dev`, port 3046, React HMR) + Solid Queue (`bin/jobs start --mode async`, one process). Web uses port 3000; if that's taken, `bin/dev` asks and defaults to the next free port from 3001 up (it prints `==> Using port N`). Check `lsof -iTCP:3000 -sTCP:LISTEN` before starting another server, and set `SCREENSHOT_BASE_URL` for `bin/screenshot` when it isn't 3000.
- For a throwaway server: `DISABLE_SPRING=1 bin/rails server -p <port>` alone works; without a Vite dev server, vite_rails builds `public/vite-dev` on the first request (and again when sources change). Worktrees need `bun install` first (no shared node_modules).
- Auth: `GET /dev/login_as_admin` signs in as admin — works for both curl cookie jars (`curl -c jar -L`) and Playwright.
- Admin pages need `-H "Accept: text/html"` with curl or they 302.

## Flows worth driving

- **Member order**: `/menu` (React) → pick a day on an item → Add to cart → Submit/Update Order. Credits counter must move; "We've got your order!" confirms. Edit Order → × an item → Update refunds the credit.
- **Guest buy**: `/menu` logged out shows cash prices; cart total fills the "You pay $" box; tip % updates the charge button. Card charge stays disabled in dev — no `STRIPE_PUBLISHABLE_KEY` in `.env` (expect 2 Stripe IntegrationErrors in console; pre-existing, ignore, along with 1 React hooks-order warning in Layout).
- **Admin**: `/admin/orders` (find the order), `/admin/orders/<id>/edit` → Update round-trip. `/admin/activity_feed`, `/admin/error_events` (+ `.txt` format), `/admin/uptime_checks`, engines `/blazer`, `/jobs`, `/letter_opener`.
- **Email pipeline**: order updates enqueue `ActionMailer::MailDeliveryJob`; confirm delivery in `/letter_opener` (rich view shows the MJML-rendered email).
- **Jobs**: `psql -d motzi -c "select kind, pid, last_heartbeat_at from solid_queue_processes"` — `Supervisor(async)`, Worker, Dispatcher and Scheduler rows (all one pid in async mode) with fresh heartbeats prove jobs are up. Development schedules only local-only recurring jobs (`config/recurring.yml`), e.g. `SampleProcessMemoryJob` at :01, :11, … `solid_queue_jobs` timestamps are UTC — don't compare against local `now()`.
- **Probes**: `/nonexistent` → custom 404 via ErrorsController; `/health/admin` without token → 404; `POST /reply_ingress` bad secret → 401; `POST /error_events` JSON → 204 + row in `error_events`.

## Gotchas

- Dev DB `motzi` is shared across worktrees and the main checkout — other sessions' migrations show up in your server (PendingMigrationError) and in `db:migrate` schema dumps.
