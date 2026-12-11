// The pizza kitchen's Orders page refreshes itself during service, so an
// order placed after the deadline turns up (with its NEW badge) without
// anyone reloading. Every `[data-live]` element (each with an id) is swapped
// for the same element from a fresh copy of the page. What the cook is in the
// middle of is kept: an open "Move to another time", the scroll position
// (anchored on the order at the top of the screen), and nothing is swapped
// while a field inside is focused or a form is being sent.

export const REFRESH_MS = 45_000;

type Fetcher = (url: string) => Promise<string>;

const defaultFetch: Fetcher = (url) =>
  fetch(url, {
    headers: { Accept: "text/html" },
    credentials: "same-origin",
  }).then((res) => {
    if (!res.ok) throw new Error(`refresh failed: ${res.status}`);
    return res.text();
  });

// A field inside a live region has focus: the cook is choosing something
function busy(doc: Document) {
  const active = doc.activeElement;
  if (!active || active === doc.body) return false;
  if (!active.closest("[data-live]")) return false;
  return active.matches("input, select, textarea");
}

// The first order showing at the top of the screen, and where it is
function anchor(doc: Document) {
  const orders = Array.from(
    doc.querySelectorAll<HTMLElement>("[data-live] [id^='order-']")
  );
  const top = orders.find((el) => el.getBoundingClientRect().bottom > 0);
  return top ? { id: top.id, top: top.getBoundingClientRect().top } : null;
}

// Swaps the live regions for those in `html`. Returns how many it swapped.
export function applyRefresh(html: string, doc: Document = document) {
  // an inert document: its scripts never run
  const fresh = doc.implementation.createHTMLDocument("");
  fresh.documentElement.innerHTML = html;
  const openDetails = new Set(
    Array.from(doc.querySelectorAll<HTMLDetailsElement>("details[open]"))
      .map((d) => d.id)
      .filter(Boolean)
  );
  const before = anchor(doc);

  let swapped = 0;
  doc.querySelectorAll<HTMLElement>("[data-live][id]").forEach((el) => {
    const next = fresh.getElementById(el.id);
    if (!next) return;
    el.replaceWith(doc.importNode(next, true));
    swapped++;
  });

  openDetails.forEach((id) => {
    const details = doc.getElementById(id);
    if (details?.tagName === "DETAILS") details.setAttribute("open", "");
  });

  if (before) {
    const after = doc.getElementById(before.id);
    if (after) {
      const shift = after.getBoundingClientRect().top - before.top;
      if (shift) doc.defaultView?.scrollBy(0, shift);
    }
  }
  return swapped;
}

// Starts refreshing every `ms` while the page is visible (and once on coming
// back to it). Returns a function that stops it.
export function startKitchenRefresh({
  doc = document,
  ms = REFRESH_MS,
  fetchPage = defaultFetch,
}: { doc?: Document; ms?: number; fetchPage?: Fetcher } = {}) {
  if (!doc.querySelector("[data-live][id]")) return () => {};

  const hidden = () => doc.visibilityState === "hidden";
  let sending = false;
  let inFlight = false;
  const onSubmit = () => {
    sending = true;
  };
  doc.addEventListener("submit", onSubmit, true);

  const refresh = () => {
    if (inFlight || sending || hidden() || busy(doc)) return;
    inFlight = true;
    fetchPage(doc.location.href)
      .then((html) => {
        if (!sending && !busy(doc)) applyRefresh(html, doc);
      })
      .catch((err) => console.warn("[kitchen] refresh skipped", err))
      .finally(() => {
        inFlight = false;
      });
  };

  const timer = setInterval(refresh, ms);
  const onVisible = () => {
    if (!hidden()) refresh();
  };
  doc.addEventListener("visibilitychange", onVisible);

  return () => {
    clearInterval(timer);
    doc.removeEventListener("visibilitychange", onVisible);
    doc.removeEventListener("submit", onSubmit, true);
  };
}
