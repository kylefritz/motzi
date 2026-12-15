---
name: llm-evals
description: Motzi's two LLM-judged test suites - the Playwright visual tests (email and marketing page screenshots checked by Claude Haiku) and the anomaly report eval (`rake ai:eval`, labeled weeks, regression baseline, free in-session replay). Use when changing email templates, mailer partials or styles, marketing page layout, `app/prompts/anomaly_detection.txt`, `ActivityFeed#to_text`, `AnomalyDetector` or the anomaly model; when running or reading `bunx playwright test`, `rake ai:eval`, `rake ai:eval_baseline` or `rake ai:dump_prompts`; or for the monthly "LLM evals" issue.
---

# LLM evals: visual tests and the anomaly report eval

Both run monthly and on demand, never per PR. The `LLM evals` workflow
(`.github/workflows/llm-evals.yml`) runs the visual suite on the 1st of each month and opens (or
comments on) a "Monthly LLM eval run" issue with the anomaly eval commands.

## Visual tests (`bunx playwright test`)

Playwright screenshots the emails listed in `test/visual/email-screenshots.spec.ts` (6 today; the
other MJML emails, such as `credits_added_email`, `credit_balance_email` and `feedback_received`,
aren't in the list) and the 4 marketing pages in `test/visual/marketing-screenshots.spec.ts` (home,
about, subscribe, contact), at mobile (iPhone 14) and desktop viewports. Each screenshot goes to
Claude Haiku for visual QA (overlapping text, broken layout, clipped content), so a run is one Haiku
call per test: (emails + pages) × 2 viewports, 20 today.

**Cadence:** monthly and on demand (Actions → LLM evals → Run workflow, or
`gh workflow run llm-evals.yml`). CI loads the committed test fixtures into a throwaway dev database,
so no production data is involved; the mailer previews only need one order, credit item, user, menu
and analysis. CI retries a failed test once (a fresh Haiku judgment). Needs the `ANTHROPIC_API_KEY`
repo secret.

```
bunx playwright test                              # all of them
bunx playwright test --project mobile             # mobile only
bunx playwright test --grep "havent_ordered"      # one email
```

**When to run locally:** after changing email templates (`.mjml`), shared mailer partials
(`app/views/shared_mailer/`), or the `_head.html.erb` styles.

**Requirements:** Rails on localhost:3000 (`PLAYWRIGHT_BASE_URL` to override), `ANTHROPIC_API_KEY`
in `.env`, Chromium (`bunx playwright install chromium`).

**Files:**
- `playwright.config.ts`: project config (mobile/desktop viewports)
- `test/visual/email-screenshots.spec.ts`, `test/visual/marketing-screenshots.spec.ts`: the tests
- `test/visual/email-check-prompt.txt`, `test/visual/marketing-check-prompt.txt`: Claude's visual QA
  prompts (edit to tune what it checks)
- `test/visual/screenshots/`: output (gitignored)

## Anomaly report eval (`rake ai:eval`)

`rake ai:eval` replays the nightly anomaly report agent against labeled historical weeks (real prod
data via `bin/seed_local`) and grades each report on three axes: status accuracy (deterministic
parse), required findings caught, and noise violations (false alarms). Findings are judged by Claude
Haiku (`ANOMALY_JUDGE_MODEL` to override). Models: the report runs on Sonnet 5.5
(`AnomalyDetector::DEFAULT_MODEL`, switchable in `/admin/activity_feed`); the judge, the spam scan
and the visual QA run on Haiku 5.5.

```
rake ai:eval                # all labeled weeks (~$2.50, ~5 min at EVAL_THREADS=3)
rake "ai:eval[26w14]"       # one week
rake ai:eval_report         # re-print last scorecard + failure details
rake "ai:eval_dry[26w14]"   # show prompt without calling Claude
rake ai:eval_baseline       # accept the latest scorecard as the baseline (no API calls; FILE=... to pick one)
```

**Free replay (no API spend):** when tuning the prompt or the feed, replay weeks with in-session
agents before paying for `rake ai:eval`. `rake "ai:dump_prompts[26w46 26w45]"` writes each week's
exact system prompt and user message to `tmp/ai_eval/prompts/<week>.txt` (no argument: every labeled
week). Give each file to a subagent on the report's model (Sonnet) with the instruction to answer as
that API call would, using nothing but the file, and write the report to a file; then grade the
reports against `test/anomaly_expectations.yml` yourself. To replay current production data, run
`bin/seed_local` (it replaces the local `motzi` database with a copy of Railway prod), then
`rake "ai:dump_prompts[...]"`. To keep your dev database as it is, load prod into a second one
instead: `bin/seed_local --db motzi_eval`, then
`DATABASE_URL=postgres://localhost/motzi_eval rake "ai:dump_prompts[...]"`. A replay can't set the
API's effort level and isn't the regression gate: run `rake ai:eval` once before accepting a new
baseline.

**Regression gate:** `test/anomaly_eval_baseline.yml` records the last accepted outcome per week:
whether the status matched, plus caught/missed for each `must_flag` and clean/violated for each
`must_not_flag`. After scoring, `rake ai:eval` prints regressed, improved, flaky and unchanged weeks,
and **exits non-zero if anything that was good in the baseline went bad**. Comparison is per item, so
a week with a known miss still fails if a different item regresses. Improvements, new weeks and new
labels never fail the run.
- *Noise policy:* status regressions fail immediately. The status is parsed deterministically from
  the report. Findings verdicts come from the Haiku judge, which can flip on identical text, so a
  week whose only regressions are findings gets its saved report re-judged once (the agent is not
  re-run). It fails only if the regression survives; otherwise it's reported as FLAKY. Logic and
  tests: `AnomalyEvalBaseline`, `test/services/anomaly_eval_baseline_test.rb`.
- *Accepting changes:* when a regression is intended (e.g. a label or prompt change), or to seed the
  baseline the first time, run `rake ai:eval_baseline` and commit the YAML. A single-week run only
  refreshes that week. Errored weeks are never written.

**Local only.** The eval replays real production data (`bin/seed_local`, which includes member PII),
so it must never run in GitHub Actions or any other third-party runner, and CI gets no Railway
credentials.

**Ground truth:** `test/anomaly_expectations.yml`, per week: `expected_status`, `must_flag` (real
incidents the report must catch), `must_not_flag` (noise it must not raise as findings). Labels are
derived from real history: stored nightly analyses, operator replies, error_events, rapid-duplicate
email checks, and incident-fix commits. Update labels when a new real incident happens or a new
noise pattern is identified.

**When to run:** after changing `app/prompts/anomaly_detection.txt`, `ActivityFeed#to_text`,
`AnomalyDetector`, or the anomaly model setting. Requires `ANTHROPIC_API_KEY` and a seeded local DB.

The eval only replays weeks whose email log is still in Postgres (the week and the 4 before it newer
than the 12-month archive cutoff, see `EmailArchive`); `rake ai:eval` prints the weeks it skips.
