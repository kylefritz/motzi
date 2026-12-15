# log-drain

Production logs → R2, with 30-day retention, at `logs.thepuff.co`. Railway has
no log drain, so the Rails app ships its own log here (`LogShipper`,
`lib/log_shipper.rb`), and `bin/prod-logs` reads it back. It runs on
Cloudflare's free tier.

- `POST https://logs.thepuff.co/<app>/ingest`: the app's own shipped log.
  `Authorization: Bearer <DRAIN_TOKEN>`; body
  `{"lines":[{"t":"<iso time>","source":"app","proc":"web","msg":"…"}]}`
  (at most 5,000 lines / 1MB). Each record becomes
  `<t> <source>[<proc>]: <msg>`, one line per row of a multi-line `msg`, and
  is buffered in a Durable Object (SQLite), which writes one R2 object per
  minute (or per 1MB) under `<app>/YYYY/MM/DD/HH/`. An optional `X-Batch-Id`
  header makes a retried batch store once.
- `GET https://logs.thepuff.co/<app>/logs?since=30m&until=<iso>&q=<text>`:
  reads them back, oldest first, including the not-yet-flushed buffer.
  `Authorization: Bearer <READ_TOKEN>`. Long windows are paged: repeat the
  request with `cursor=<X-Next-Cursor>` until the header is absent.
  `bin/prod-logs` in the Rails app does this for you.
- `POST https://logs.thepuff.co/<app>/drain`: a Heroku HTTPS log drain
  (logplex frames, basic auth with `DRAIN_TOKEN` as the password). Only the
  retired Heroku app uses it now: it's a redirect to motzibread.com
  (`heroku-redirect/`), and `bin/heroku-redirects` counts its lines. Frames
  become `heroku logs` lines in the same buffer; a batch whose frame count
  doesn't match `Logplex-Msg-Count` gets a 400 so Logplex retries it, and a
  retried `Logplex-Frame-Id` is stored only once.

Apps allowed in the path are listed in `APPS` (`wrangler.toml`).

## Free-tier budget

At `info`, motzi logs roughly 15MB a day (~450MB per 30 days of R2's free
10GB). The minute buffer keeps R2 writes around 1,440 a day (free: 1M a
month); each POST is one Worker request, one Durable Object request and two
SQLite row writes (free: 100k a day each).

## Setup

```
bun install
bunx wrangler r2 bucket create thepuff-logs
bunx wrangler r2 bucket lifecycle add thepuff-logs expire-30d --expire-days 30
bunx wrangler deploy                       # custom domain logs.thepuff.co
bunx wrangler secret put DRAIN_TOKEN       # ruby -rsecurerandom -e 'puts SecureRandom.hex(32)'
bunx wrangler secret put READ_TOKEN
```

Then on Railway's `web` service (each change redeploys it):

- `LOG_SHIP_URL=https://logs.thepuff.co/motzi` and `LOG_SHIP_TOKEN=<DRAIN_TOKEN>`
  turn the shipper on (optional `LOG_SHIP_PROCESS`, default `web`).
- `LOG_DRAIN_URL=https://logs.thepuff.co/motzi` and
  `LOG_DRAIN_READ_TOKEN=<READ_TOKEN>` are what `bin/prod-logs` reads (from your
  env, or from `railway variables --service web`).

## Rotating tokens

- `DRAIN_TOKEN`: `wrangler secret put DRAIN_TOKEN`, then set `LOG_SHIP_TOKEN`
  on Railway's `web` to the same value. Lines shipped between the two steps
  are refused, so do them back to back. The Heroku redirect app's drain URL
  carries the token too: `heroku drains` on `motzibread`, add one with the new
  token (`https://heroku:<DRAIN_TOKEN>@logs.thepuff.co/motzi/drain`), remove
  the old one.
- `READ_TOKEN`: `wrangler secret put READ_TOKEN`, then set
  `LOG_DRAIN_READ_TOKEN` on Railway's `web` (and anywhere you export it).

## Tests

`bun test` (ingest and logplex parsing, keys, filters) and `bun run typecheck`.
