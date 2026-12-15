# motzibread.herokuapp.com redirect

The retired Heroku app `motzibread` runs only this folder: a dependency-free Node server that sends every request to https://motzibread.com, path and query kept (301 for GET/HEAD, 308 for everything else). Production is on Railway; this exists so old `motzibread.herokuapp.com` links in emails and bookmarks still land.

It has no database and no add-ons except SendGrid. Leave that add-on alone: it provisioned the SendGrid account, which Railway may still send mail through. The dyno is one Basic web dyno ($7/mo). Eco ($5/mo flat, shared across the account, sleeps after 30 idle minutes) would also work, but the account isn't subscribed to Eco.

## Is anyone still using it?

Each redirect logs a `redirect status=… method=… path=… ua=… ref=…` line, which Heroku sends to the log drain (30 days). `bin/heroku-redirects` (or `--since 7d`) counts them per day as people, bots and requests with no user agent (mostly a monitor that GETs /menu about once a minute). When "people" stays near zero, cancel the app. Before then, make sure the hello@ auto-reply no longer links motzibread.herokuapp.com.

## Deploy

Heroku builds this folder, not the repo root. **GitHub auto-deploy must stay off** (Heroku dashboard → Deploy): when it was left on, every merge to `master` rebuilt the repo root, which has no Procfile and no `start` script, so the dyno ran `npm start`, crashed, and the redirect served 503s from v658 to v665 (fixed 2026-12-15). Check it with `curl -s https://kolkrabbi.heroku.com/apps/6f1f0c37-2520-4412-960b-22460db9fab9/github -H "Authorization: Bearer $(heroku auth:token)" | jq .auto_deploy` (expect `false`).

Without the heroku-builds plugin, use the Platform API:

```sh
tar -czf /tmp/redirect.tgz -C heroku-redirect .
curl -s -X POST https://api.heroku.com/sources -H "Accept: application/vnd.heroku+json; version=3" \
  -H "Authorization: Bearer $(heroku auth:token)" > /tmp/source.json
curl -s -X PUT --data-binary @/tmp/redirect.tgz -H "Content-Type:" "$(jq -r .source_blob.put_url /tmp/source.json)"
curl -s -X POST https://api.heroku.com/apps/motzibread/builds -H "Accept: application/vnd.heroku+json; version=3" \
  -H "Content-Type: application/json" -H "Authorization: Bearer $(heroku auth:token)" \
  -d "{\"source_blob\":{\"url\":\"$(jq -r .source_blob.get_url /tmp/source.json)\"}}"
```

The app's buildpack is `heroku/nodejs`. Check with `curl -sI https://motzibread.herokuapp.com/menu` (expect a 301 to motzibread.com).
