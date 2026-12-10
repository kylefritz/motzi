import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  esc,
  requestHtml,
  selectorOf,
  snippet,
  type EarlierRequest,
} from "../../../app/javascript/lib/askKyle";

beforeEach(() => {
  document.body.innerHTML = `
    <main>
      <section id="orders"><p>One</p><p>Two <button aria-label="Move order">Move</button></p></section>
      <div data-comment-id="banner" data-comment-label="Banner">Hours</div>
    </main>`;
});

// other suites look for the first <button> in the document
afterEach(() => {
  document.body.innerHTML = "";
});

const request = (over: Partial<EarlierRequest> = {}): EarlierRequest => ({
  id: 7,
  created: "2026-12-10T15:00:00Z",
  author: "Ezra",
  mine: false,
  body: "The Move button is too small",
  view: "0,120",
  pins: [],
  status: "open",
  reply: null,
  hasImage: false,
  ...over,
});

test("selectorOf: a marked element, an id, or a short path from the nearest id", () => {
  expect(selectorOf(document.querySelector("[data-comment-id]")!)).toBe(
    '[data-comment-id="banner"]'
  );
  expect(selectorOf(document.getElementById("orders")!)).toBe("#orders");
  expect(selectorOf(document.querySelector("button")!)).toBe(
    "#orders > p:nth-of-type(2) > button"
  );
});

test("snippet: the label, else the words, trimmed", () => {
  expect(snippet(document.querySelector("button")!)).toBe("Move order");
  expect(snippet(document.querySelector("#orders p")!)).toBe("One");
});

test("a request shows who sent it, its status and the things pointed at", () => {
  const html = requestHtml(
    request({
      pins: [
        { n: 1, label: "Move" },
        { n: 2, label: null },
      ],
    }),
    "/change_requests"
  );
  expect(html).toContain("Ezra");
  expect(html).toContain('data-status="open">Sent<');
  expect(html).toContain("1: Move · 2: a spot");
  expect(html).not.toContain("fb-reply");
  expect(html).not.toContain("Picture");
});

test("Kyle's reply shows under the request, with the picture link", () => {
  const html = requestHtml(
    request({
      mine: true,
      status: "done",
      reply: "Done in #545",
      hasImage: true,
    }),
    "/change_requests"
  );
  expect(html).toContain("You ·");
  expect(html).toContain('data-status="done">Done<');
  expect(html).toContain(
    '<div class="fb-reply"><b>Kyle:</b> Done in #545</div>'
  );
  expect(html).toContain('href="/change_requests/7/picture"');
});

test("the PR or issue that resolved it is linked under the reply", () => {
  const html = requestHtml(
    request({
      status: "done",
      reply: "Made it full width.",
      resolvedByUrl: "https://github.com/kylefritz/motzi/pull/545",
      resolvedByLabel: "PR #545",
    }),
    "/change_requests"
  );
  expect(html).toContain(
    '<b>Kyle:</b> Made it full width. <a class="fb-resolved" href="https://github.com/kylefritz/motzi/pull/545" target="_blank" rel="noopener">PR #545</a>'
  );
  // anything that isn't a GitHub link is never made a link
  const odd = requestHtml(
    request({ reply: "ok", resolvedByUrl: "javascript:alert(1)" }),
    "/change_requests"
  );
  expect(odd).not.toContain("fb-resolved");
});

test("what people typed is never read as HTML", () => {
  const html = requestHtml(
    request({ body: '<img src=x onerror="alert(1)">', reply: "<b>hi</b>" }),
    "/change_requests"
  );
  expect(html).not.toContain("<img");
  expect(html).toContain("&lt;img src=x onerror=&quot;alert(1)&quot;&gt;");
  expect(html).toContain("&lt;b&gt;hi&lt;/b&gt;");
  expect(esc(null)).toBe("");
});
