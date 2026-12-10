// What's New "Show me" links land with ?whats_new=<key>. The thing the entry
// announces is tagged data-whats-new="<key>" on the page (config/whats_new.yml).
// Scroll to it, pulse a purple outline, then take the param off the URL so a
// reload or a shared link doesn't replay it.
//
// Plain DOM, no React: it runs on server-rendered admin pages (admin_mobile.ts),
// the pizza kitchen (entrypoints/whats_new_highlight.ts) and the member menu
// (menu.tsx). React islands (the menu, the builder) render after the page
// loads, so it watches the DOM for a few seconds before giving up.

export const HIGHLIGHT_PARAM = "whats_new";
export const HIGHLIGHT_CLASS = "whats-new-highlight";
const HIGHLIGHT_MS = 6000;
const WAIT_FOR_TARGET_MS = 8000;
const KEY_FORMAT = /^[a-z0-9-]+$/;
const STYLE_ID = "whats-new-highlight-style";

// One place for the look, whichever stylesheet the page has (admin, kitchen,
// menu). An inset outline can't shift layout or get clipped by an
// overflow-hidden parent. Motzi Purple, from the design system tokens, with a
// Wheat ring inside it so it still shows on the purple admin and kitchen bars.
const CSS = `
.${HIGHLIGHT_CLASS} {
  outline: 3px solid var(--motzi-purple, #352C63);
  outline-offset: -3px;
  box-shadow: inset 0 0 0 6px var(--motzi-wheat, #F7E4C6);
  border-radius: 4px;
  animation: whats-new-pulse 1.2s ease-in-out 4;
}
@keyframes whats-new-pulse { 50% { outline-color: transparent; box-shadow: none; } }
@media (prefers-reduced-motion: reduce) {
  .${HIGHLIGHT_CLASS} { animation: none; }
}
`;

function addStyle(doc: Document) {
  if (doc.getElementById(STYLE_ID)) return;
  const style = doc.createElement("style");
  style.id = STYLE_ID;
  style.textContent = CSS;
  doc.head.appendChild(style);
}

function isVisible(element: Element): boolean {
  return element.getClientRects().length > 0;
}

/** The key in a URL's query, or null if there's none or it isn't a key. */
export function highlightKey(search: string): string | null {
  const key = new URLSearchParams(search).get(HIGHLIGHT_PARAM);
  return key && KEY_FORMAT.test(key) ? key : null;
}

/** Pulses every visible element with this key. False if none is on the page yet. */
export function highlightTargets(
  key: string,
  root: Document = document,
  hasLayout: (el: Element) => boolean = isVisible
): boolean {
  const targets = [
    ...root.querySelectorAll(`[data-whats-new="${key}"]`),
  ].filter(hasLayout);
  if (targets.length === 0) return false;

  addStyle(root);
  targets.forEach((target) => target.classList.add(HIGHLIGHT_CLASS));
  targets[0].scrollIntoView?.({ behavior: "smooth", block: "center" });
  window.setTimeout(
    () => targets.forEach((t) => t.classList.remove(HIGHLIGHT_CLASS)),
    HIGHLIGHT_MS
  );
  return true;
}

function stripParam() {
  const url = new URL(window.location.href);
  url.searchParams.delete(HIGHLIGHT_PARAM);
  window.history.replaceState(window.history.state, "", url);
}

/** Highlights the target named in the URL, waiting a few seconds for it to render. */
export function runWhatsNewHighlight(
  hasLayout: (el: Element) => boolean = isVisible
): void {
  const key = highlightKey(window.location.search);
  if (!key) return;

  if (highlightTargets(key, document, hasLayout)) {
    stripParam();
    return;
  }

  const observer = new window.MutationObserver(() => {
    if (highlightTargets(key, document, hasLayout)) done();
  });
  const timeout = window.setTimeout(done, WAIT_FOR_TARGET_MS);
  function done() {
    observer.disconnect();
    window.clearTimeout(timeout);
    stripParam();
  }
  observer.observe(document.body, { childList: true, subtree: true });
}

/** Runs once the DOM is ready. */
export function setupWhatsNewHighlight(): void {
  if (document.readyState === "loading")
    document.addEventListener("DOMContentLoaded", () => runWhatsNewHighlight());
  else runWhatsNewHighlight();
}
