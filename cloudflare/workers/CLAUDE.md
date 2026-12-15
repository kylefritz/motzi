# Cloudflare Workers

Deployed via [Wrangler](https://developers.cloudflare.com/workers/wrangler/). Each subdirectory is a separate worker with its own `wrangler.toml`.

## Deploy

```bash
cd cloudflare/workers/<worker-name>
bun install
wrangler deploy
```

## Workers

### reply-ingress

Receives email replies at `motzi-analysis-replies@thepuff.co` via Cloudflare Email Routing. Cloudflare already rejects unauthenticated inbound mail (SPF+DKIM) before the worker runs, so the worker parses the MIME body, extracts the `In-Reply-To` header (shaped like `analysis-<id>@motzibread.com`; mail sent before the Railway move used `@motzibread.herokuapp.com`, which still matches), and POSTs to the Motzi `/reply_ingress` endpoint with a shared secret. If Motzi rejects, the worker bounces the message back to the sender with an explanation.

### log-drain

Receives the Rails app's own shipped log (`LogShipper`, POST `/<app>/ingest`; Railway has no log drain) at `logs.thepuff.co` and stores the lines in the R2 bucket `thepuff-logs` for 30 days; `bin/prod-logs` reads them back. `/<app>/drain` still takes the retired Heroku redirect app's logplex drain (`bin/heroku-redirects` counts those lines). Secrets: `DRAIN_TOKEN` (write) and `READ_TOKEN` (read). It has tests: `bun test` and `bun run typecheck` in the worker directory (CI's `test_workers` job runs them). Setup and token rotation are in its `README.md`.
