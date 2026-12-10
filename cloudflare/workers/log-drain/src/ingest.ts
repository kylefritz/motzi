// Pure helpers for the JSON ingest route (POST /<app>/ingest), which an app
// that isn't on Heroku (Railway has no log drain) uses to ship its own logs.
// Records become the same `heroku logs`-style lines the logplex drain stores,
// so reads, filters and the Rails parsers don't change:
//
//   {"lines":[{"t":"2026-12-10T20:01:51.596325Z","source":"app","proc":"web","msg":"…"}]}
//   → "2026-12-10T20:01:51.596325Z app[web]: …"

// Bigger batches get a 413; the Rails shipper sends at most 500 lines.
export const MAX_INGEST_BYTES = 1_000_000;
export const MAX_INGEST_LINES = 5_000;

const NAME = /^[A-Za-z0-9._-]{1,32}$/;

export type IngestResult =
  { ok: true; lines: string[] } | { ok: false; error: string };

export function parseIngest(body: string, now: number): IngestResult {
  let parsed: unknown;
  try {
    parsed = JSON.parse(body);
  } catch {
    return { ok: false, error: "Body is not JSON" };
  }
  const records =
    parsed && typeof parsed === "object" && "lines" in parsed
      ? (parsed as { lines: unknown }).lines
      : undefined;
  if (!Array.isArray(records)) {
    return { ok: false, error: 'Expected {"lines": [...]}' };
  }
  if (records.length > MAX_INGEST_LINES) {
    return { ok: false, error: `At most ${MAX_INGEST_LINES} lines per batch` };
  }

  const lines: string[] = [];
  for (const record of records) {
    if (!record || typeof record !== "object") {
      return { ok: false, error: "Each line must be an object" };
    }
    const line = recordToLines(record as Record<string, unknown>, now);
    if (!line) return { ok: false, error: "Each line needs a string msg" };
    lines.push(...line);
  }
  return { ok: true, lines };
}

// A message with newlines becomes one line per row, each with the timestamp
// and source, the way Heroku splits a multi-line write to stdout.
export function recordToLines(
  record: Record<string, unknown>,
  now: number
): string[] | null {
  const { msg } = record;
  if (typeof msg !== "string") return null;
  // Keep the sender's text when it parses, so microseconds survive. Reads
  // take the timestamp up to the first space, so it can't contain one.
  const timestamp =
    typeof record.t === "string" &&
    !/\s/.test(record.t) &&
    !Number.isNaN(Date.parse(record.t))
      ? record.t
      : new Date(now).toISOString();
  const source = name(record.source, "app");
  const proc = name(record.proc, "web");
  const rows = msg.replace(/\r?\n$/, "").split(/\r?\n/);
  return rows.map((row) => `${timestamp} ${source}[${proc}]: ${row}`);
}

// The sender's X-Batch-Id, namespaced so it can't collide with a
// Logplex-Frame-Id. A retried batch with the same id is stored once.
export function batchId(header: string | null): string | null {
  return header && /^[A-Za-z0-9_-]{8,64}$/.test(header)
    ? `ingest:${header}`
    : null;
}

function name(value: unknown, fallback: string): string {
  return typeof value === "string" && NAME.test(value) ? value : fallback;
}
