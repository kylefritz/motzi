import { afterEach, expect, mock, test } from "bun:test";

import {
  pageRelease,
  reloadIfStale,
} from "../../../app/javascript/lib/staleRelease";

// A /menu tab still running the code from before #570 failed a $0 holiday
// checkout three times after the fix was live (error_events #4178, #4179,
// #4180; #613). A page whose JavaScript is older than menu.json's release
// reloads, once per release.

const setMeta = (content: string | null) => {
  document.querySelector('meta[name="motzi-release"]')?.remove();
  if (content === null) return;
  const meta = document.createElement("meta");
  meta.name = "motzi-release";
  meta.content = content;
  document.head.appendChild(meta);
};

const memoryStorage = () => {
  const values = new Map<string, string>();
  return {
    getItem: (k: string) => values.get(k) ?? null,
    setItem: (k: string, v: string) => void values.set(k, v),
  };
};

afterEach(() => setMeta(null));

test("reads the page's release from its meta tag", () => {
  setMeta("abc123");
  expect(pageRelease()).toBe("abc123");
  setMeta(null);
  expect(pageRelease()).toBeNull();
});

test("reloads when the server's release is newer than the page's", () => {
  setMeta("old");
  const reload = mock(() => {});
  expect(reloadIfStale("new", { storage: memoryStorage(), reload })).toBe(true);
  expect(reload).toHaveBeenCalledTimes(1);
});

test("doesn't reload when the releases match", () => {
  setMeta("same");
  const reload = mock(() => {});
  expect(reloadIfStale("same", { storage: memoryStorage(), reload })).toBe(
    false
  );
  expect(reload).not.toHaveBeenCalled();
});

test("doesn't reload when either release is blank (dev, test)", () => {
  const reload = mock(() => {});
  setMeta(null);
  expect(reloadIfStale("new", { storage: memoryStorage(), reload })).toBe(
    false
  );
  setMeta("old");
  expect(reloadIfStale(null, { storage: memoryStorage(), reload })).toBe(false);
  expect(reloadIfStale("", { storage: memoryStorage(), reload })).toBe(false);
  expect(reload).not.toHaveBeenCalled();
});

test("reloads at most once for the same release, so it can't loop", () => {
  setMeta("old"); // e.g. a cached page that still says old after the reload
  const storage = memoryStorage();
  const reload = mock(() => {});
  expect(reloadIfStale("new", { storage, reload })).toBe(true);
  expect(reloadIfStale("new", { storage, reload })).toBe(false);
  expect(reload).toHaveBeenCalledTimes(1);
  // a later deploy gets its own reload
  expect(reloadIfStale("newer", { storage, reload })).toBe(true);
  expect(reload).toHaveBeenCalledTimes(2);
});

test("without session storage it never reloads", () => {
  setMeta("old");
  const reload = mock(() => {});
  expect(reloadIfStale("new", { storage: null, reload })).toBe(false);
  expect(reload).not.toHaveBeenCalled();
});
