import { expect, mock, test } from "bun:test";

const installGlobalErrorReporter = mock(() => {});

mock.module("../../app/javascript/lib/errorReporter", () => ({
  reportError: () => {},
  reportException: () => {},
  installGlobalErrorReporter,
}));

// admin_mobile.ts is loaded on every ActiveAdmin page; browser errors there
// used to go nowhere.
test("admin pages install the browser error reporter", async () => {
  await import("../../app/javascript/entrypoints/admin_mobile");
  expect(installGlobalErrorReporter).toHaveBeenCalledTimes(1);
});
