import { describe, expect, test } from "bun:test";
import {
  batchId,
  MAX_INGEST_LINES,
  parseIngest,
  recordToLines,
} from "../src/ingest";
import { batchRange, filterLines, lineTime } from "../src/logplex";

const NOW = Date.UTC(2026, 11, 10, 20, 0, 0);

describe("parseIngest", () => {
  test("turns records into the same lines the logplex drain stores", () => {
    const body = JSON.stringify({
      lines: [
        {
          t: "2026-12-10T20:01:51.596325Z",
          source: "app",
          proc: "web",
          msg: 'I, [2026-12-10T20:01:51.596325 #12]  INFO -- : [abc] Started GET "/menu"\n',
        },
      ],
    });
    expect(parseIngest(body, NOW)).toEqual({
      ok: true,
      lines: [
        '2026-12-10T20:01:51.596325Z app[web]: I, [2026-12-10T20:01:51.596325 #12]  INFO -- : [abc] Started GET "/menu"',
      ],
    });
  });

  test("lines read back by time and match filters", () => {
    const result = parseIngest(
      JSON.stringify({
        lines: [
          { t: "2026-12-10T20:01:00.000000Z", msg: "first status=500" },
          { t: "2026-12-10T20:02:00.000000Z", msg: "second" },
        ],
      }),
      NOW
    );
    if (!result.ok) throw new Error(result.error);
    expect(lineTime(result.lines[0])).toBe(Date.UTC(2026, 11, 10, 20, 1));
    expect(batchRange(result.lines, NOW)).toEqual({
      first: Date.UTC(2026, 11, 10, 20, 1),
      last: Date.UTC(2026, 11, 10, 20, 2),
    });
    expect(
      filterLines(
        result.lines,
        Date.UTC(2026, 11, 10, 20, 0),
        Date.UTC(2026, 11, 10, 21, 0),
        "STATUS=500"
      )
    ).toEqual(["2026-12-10T20:01:00.000000Z app[web]: first status=500"]);
  });

  test("rejects bodies that aren't a lines array", () => {
    expect(parseIngest("nope", NOW).ok).toBe(false);
    expect(parseIngest("[]", NOW).ok).toBe(false);
    expect(parseIngest('{"lines": {}}', NOW).ok).toBe(false);
    expect(parseIngest('{"lines": [1]}', NOW).ok).toBe(false);
    expect(parseIngest('{"lines": [{"t": "x"}]}', NOW).ok).toBe(false);
  });

  test("caps the batch size", () => {
    const lines = Array.from({ length: MAX_INGEST_LINES + 1 }, () => ({
      msg: "x",
    }));
    expect(parseIngest(JSON.stringify({ lines }), NOW).ok).toBe(false);
  });

  test("an empty batch is fine", () => {
    expect(parseIngest('{"lines": []}', NOW)).toEqual({ ok: true, lines: [] });
  });
});

describe("recordToLines", () => {
  test("splits a multi-line message, each row keeping the timestamp", () => {
    expect(
      recordToLines(
        {
          t: "2026-12-10T20:00:00Z",
          msg: "Error\n  app/a.rb:1\r\n  app/b.rb:2\n",
        },
        NOW
      )
    ).toEqual([
      "2026-12-10T20:00:00Z app[web]: Error",
      "2026-12-10T20:00:00Z app[web]:   app/a.rb:1",
      "2026-12-10T20:00:00Z app[web]:   app/b.rb:2",
    ]);
  });

  test("uses the receive time when t is missing, invalid or has a space", () => {
    const expected = ["2026-12-10T20:00:00.000Z app[web]: hi"];
    expect(recordToLines({ msg: "hi" }, NOW)).toEqual(expected);
    expect(recordToLines({ t: "yesterday", msg: "hi" }, NOW)).toEqual(expected);
    expect(recordToLines({ t: "2026-12-10 19:00:00", msg: "hi" }, NOW)).toEqual(
      expected
    );
  });

  test("keeps source and proc to safe names, so they can't forge a line prefix", () => {
    expect(
      recordToLines(
        {
          t: "2026-12-10T20:00:00Z",
          source: "heroku",
          proc: "run.1",
          msg: "x",
        },
        NOW
      )
    ).toEqual(["2026-12-10T20:00:00Z heroku[run.1]: x"]);
    expect(
      recordToLines(
        {
          t: "2026-12-10T20:00:00Z",
          source: "a]: b",
          proc: "x y",
          msg: "x",
        },
        NOW
      )
    ).toEqual(["2026-12-10T20:00:00Z app[web]: x"]);
  });
});

describe("batchId", () => {
  test("namespaces a valid id so it can't match a Logplex-Frame-Id", () => {
    expect(batchId("0f3c9a1e-77aa-4b1e")).toBe("ingest:0f3c9a1e-77aa-4b1e");
  });

  test("ignores missing or odd ids", () => {
    expect(batchId(null)).toBeNull();
    expect(batchId("short")).toBeNull();
    expect(batchId("has spaces in it")).toBeNull();
    expect(batchId("x".repeat(65))).toBeNull();
  });
});
