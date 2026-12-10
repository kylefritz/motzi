import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  HIGHLIGHT_CLASS,
  highlightKey,
  highlightTargets,
  runWhatsNewHighlight,
} from "../../../app/javascript/lib/whatsNewHighlight";

// jsdom has no layout, so every element counts as visible here.
const always = () => true;

beforeEach(() => {
  document.body.innerHTML = "";
  window.history.replaceState(null, "", "/admin/orders/7");
});

afterEach(() => {
  window.history.replaceState(null, "", "/");
});

test("reads only well-formed keys from the URL", () => {
  expect(highlightKey("?whats_new=move-pickup-day")).toBe("move-pickup-day");
  expect(highlightKey("?whats_new=Move_Day")).toBeNull();
  expect(highlightKey('?whats_new="]')).toBeNull();
  expect(highlightKey("?other=1")).toBeNull();
});

test("pulses every element with the key, and adds the style once", () => {
  document.body.innerHTML = `
    <div data-whats-new="pizza-note" id="a"></div>
    <div data-whats-new="pizza-note" id="b"></div>
    <div data-whats-new="other" id="c"></div>`;
  expect(highlightTargets("pizza-note", document, always)).toBe(true);
  expect(
    document.getElementById("a")!.classList.contains(HIGHLIGHT_CLASS)
  ).toBe(true);
  expect(
    document.getElementById("b")!.classList.contains(HIGHLIGHT_CLASS)
  ).toBe(true);
  expect(
    document.getElementById("c")!.classList.contains(HIGHLIGHT_CLASS)
  ).toBe(false);

  highlightTargets("other", document, always);
  expect(document.querySelectorAll("#whats-new-highlight-style").length).toBe(
    1
  );
});

test("false when nothing on the page has the key", () => {
  expect(highlightTargets("missing", document, always)).toBe(false);
});

test("highlights from the URL and drops the param, keeping the rest", () => {
  window.history.replaceState(
    null,
    "",
    "/menu?week=26w50&whats_new=pickup-day-filter#pizza"
  );
  document.body.innerHTML = `<div data-whats-new="pickup-day-filter" id="f"></div>`;
  runWhatsNewHighlight(always);
  expect(
    document.getElementById("f")!.classList.contains(HIGHLIGHT_CLASS)
  ).toBe(true);
  expect(window.location.search).toBe("?week=26w50");
  expect(window.location.hash).toBe("#pizza");
});

test("waits for a React island that renders after the page", async () => {
  window.history.replaceState(null, "", "/menu?whats_new=pickup-day-filter");
  runWhatsNewHighlight(always);
  expect(window.location.search).toBe("?whats_new=pickup-day-filter");

  const late = document.createElement("div");
  late.dataset.whatsNew = "pickup-day-filter";
  document.body.appendChild(late);
  await new Promise((resolve) => setTimeout(resolve, 0));

  expect(late.classList.contains(HIGHLIGHT_CLASS)).toBe(true);
  expect(window.location.search).toBe("");
});
