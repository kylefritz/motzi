// Behaviors for the phone-first admin pages. Loaded on every admin page by
// config/initializers/admin_pages_head.rb; styles are admin_pages.scss.
// Plain DOM, no dependencies. Each piece does nothing on a page without its
// markup.
//
// - details[data-ap-open="wide"]: open at 769px and wider, shut on a phone
//   (the dashboard's Trends / Members / Tools folds, the pickup list's
//   by-item blocks). Opening a fold fires `resize` so charts inside lay out.
// - A link to #panel inside a shut fold opens the fold first.
// - Pickup list: filter by name as you type; "Picked up" ticks kept in
//   localStorage per pickup date for 14 days. Ticked rows move down to the
//   "Picked up" section and "Still to pick up" recounts what's left.
// - [data-ap-autofocus]: focused on a device with a mouse, never on touch
//   (that would pop the keyboard).

export const WIDE_QUERY = "(min-width: 769px)";
export const POINTER_QUERY = "(hover: hover) and (pointer: fine)";
export const PICKED_PREFIX = "ap-picked:";
export const PICKED_MAX_AGE_MS = 14 * 24 * 60 * 60 * 1000;

type PickedEntry = { at: number; ids: string[] };
type StorageLike = Pick<
  Storage,
  "getItem" | "setItem" | "removeItem" | "key" | "length"
>;

// "Renée  O'Brien" → "renee o'brien"
export function normalize(text: string): string {
  return text
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/\s+/g, " ")
    .trim();
}

// Every word typed must appear somewhere in the name ("smi meg" finds
// "Smith Meg"). An empty query matches everyone.
export function nameMatches(name: string, query: string): boolean {
  const haystack = normalize(name);
  return normalize(query)
    .split(" ")
    .every((word) => haystack.includes(word));
}

export function pickedKey(day: string): string {
  return `${PICKED_PREFIX}${day}`;
}

function parseEntry(raw: string | null): PickedEntry | null {
  if (!raw) return null;
  try {
    const entry = JSON.parse(raw);
    if (typeof entry?.at === "number" && Array.isArray(entry.ids)) {
      return { at: entry.at, ids: entry.ids.map(String) };
    }
  } catch {
    // not ours, or cut short: treat as missing
  }
  return null;
}

export function isExpired(entry: PickedEntry, now: number): boolean {
  return now - entry.at > PICKED_MAX_AGE_MS;
}

// The member ids ticked for a pickup date; [] when none, unreadable or stale.
export function readPicked(
  storage: StorageLike,
  day: string,
  now: number = Date.now()
): string[] {
  const entry = parseEntry(storage.getItem(pickedKey(day)));
  return entry && !isExpired(entry, now) ? entry.ids : [];
}

export function writePicked(
  storage: StorageLike,
  day: string,
  ids: string[],
  now: number = Date.now()
): void {
  if (ids.length === 0) {
    storage.removeItem(pickedKey(day));
    return;
  }
  const entry: PickedEntry = { at: now, ids };
  storage.setItem(pickedKey(day), JSON.stringify(entry));
}

// Drop every pickup date's ticks last touched more than 14 days ago.
export function expirePicked(
  storage: StorageLike,
  now: number = Date.now()
): string[] {
  const stale: string[] = [];
  for (let i = 0; i < storage.length; i++) {
    const key = storage.key(i);
    if (!key || !key.startsWith(PICKED_PREFIX)) continue;
    const entry = parseEntry(storage.getItem(key));
    if (!entry || isExpired(entry, now)) stale.push(key);
  }
  stale.forEach((key) => storage.removeItem(key));
  return stale;
}

function mediaMatches(query: string): boolean {
  return typeof window.matchMedia === "function"
    ? window.matchMedia(query).matches
    : false;
}

function safeStorage(): StorageLike | null {
  try {
    return window.localStorage;
  } catch {
    return null; // private mode, or storage turned off
  }
}

// ── folds ──

export function syncFolds(root: ParentNode, wide: boolean): void {
  root
    .querySelectorAll<HTMLDetailsElement>('details[data-ap-open="wide"]')
    .forEach((fold) => {
      fold.open = wide;
    });
}

// Open every shut <details> around the element a #hash points at.
export function revealTarget(root: Document, hash: string): Element | null {
  const id = decodeURIComponent(hash.replace(/^#/, ""));
  if (!id) return null;
  const target = root.getElementById(id);
  if (!target) return null;

  let opened = false;
  let fold = target.closest<HTMLDetailsElement>("details");
  while (fold) {
    if (!fold.open) {
      fold.open = true;
      opened = true;
    }
    fold = fold.parentElement?.closest<HTMLDetailsElement>("details") ?? null;
  }
  if (opened && typeof target.scrollIntoView === "function") {
    target.scrollIntoView();
  }
  return target;
}

function initFolds(): void {
  syncFolds(document, mediaMatches(WIDE_QUERY));
  if (typeof window.matchMedia === "function") {
    window
      .matchMedia(WIDE_QUERY)
      .addEventListener?.("change", (event) =>
        syncFolds(document, event.matches)
      );
  }

  // Charts drawn inside a shut fold have no width until it opens
  document
    .querySelectorAll<HTMLDetailsElement>("details.ap-fold")
    .forEach((fold) => {
      fold.addEventListener("toggle", () => {
        if (fold.open) window.dispatchEvent(new Event("resize"));
      });
    });

  const reveal = () => revealTarget(document, window.location.hash);
  window.addEventListener("hashchange", reveal);
  reveal();
}

// ── pickup list ──

// A row's items as the page wrote them: {"Rye": 2, "Baguette": 1}.
export function rowItems(row: HTMLElement): Record<string, number> {
  try {
    const items = JSON.parse(row.dataset.apItems || "{}");
    if (items && typeof items === "object" && !Array.isArray(items)) {
      const out: Record<string, number> = {};
      Object.entries(items).forEach(([name, qty]) => {
        const n = Number(qty);
        if (Number.isFinite(n)) out[name] = n;
      });
      return out;
    }
  } catch {
    // not JSON: the row counts for nothing
  }
  return {};
}

// How many of each item the rows not yet picked up are waiting for.
export function tallyOpen(
  rows: HTMLElement[],
  picked: Set<string>
): Map<string, number> {
  const tally = new Map<string, number>();
  rows.forEach((row) => {
    if (picked.has(row.dataset.apKey || "")) return;
    Object.entries(rowItems(row)).forEach(([name, qty]) => {
      tally.set(name, (tally.get(name) ?? 0) + qty);
    });
  });
  return tally;
}

function itemsLabel(n: number): string {
  return `${n} ${n === 1 ? "item" : "items"}`;
}

export function initPickupList(
  root: ParentNode,
  storage: StorageLike | null,
  now: number = Date.now()
): void {
  const tools = root.querySelector<HTMLElement>("[data-ap-pickup]");
  if (!tools) return;

  const day = tools.dataset.apPickup || "";
  const rows = Array.from(root.querySelectorAll<HTMLElement>(".ap-pickup-row"));
  const filter = tools.querySelector<HTMLInputElement>("#ap-pickup-filter");
  const clear = tools.querySelector<HTMLElement>("#ap-pickup-clear");
  const shown = tools.querySelector<HTMLElement>("#ap-pickup-shown");
  const count = tools.querySelector<HTMLElement>("#ap-pickup-count");
  const reset = tools.querySelector<HTMLElement>("#ap-pickup-reset");

  // Rows still to come stay in #pickup-rows; ticked ones move to
  // #pickup-done at the bottom. Both keep the page's (name) order.
  const openList = root.querySelector<HTMLElement>("#pickup-rows");
  const doneList = root.querySelector<HTMLElement>("#pickup-done");
  const doneSection = root.querySelector<HTMLElement>("#pickup-done-section");
  const doneCount = root.querySelector<HTMLElement>("#ap-picked-count");
  const allDone = root.querySelector<HTMLElement>("#ap-pickup-all-done");
  const tallyRows = Array.from(
    root.querySelectorAll<HTMLElement>("[data-ap-tally-item]")
  );
  const tallyTotal = root.querySelector<HTMLElement>("#ap-tally-total");

  const picked = new Set(storage ? readPicked(storage, day, now) : []);

  const render = () => {
    let pickedHere = 0;
    rows.forEach((row) => {
      const on = picked.has(row.dataset.apKey || "");
      if (on) pickedHere += 1;
      row.classList.toggle("ap-picked", on);
      row
        .querySelector(".ap-pick")
        ?.setAttribute("aria-pressed", on ? "true" : "false");
      const home = on ? doneList : openList;
      if (home) home.appendChild(row); // in page order, so each list stays sorted
    });
    if (count) count.textContent = `${pickedHere} of ${rows.length} picked up`;
    if (reset) reset.hidden = pickedHere === 0;
    if (doneSection) doneSection.hidden = !doneList || pickedHere === 0;
    if (doneCount) doneCount.textContent = String(pickedHere);
    if (openList) openList.hidden = pickedHere === rows.length;
    if (allDone) allDone.hidden = pickedHere < rows.length;

    const tally = tallyOpen(rows, picked);
    let left = 0;
    tallyRows.forEach((tallyRow) => {
      const n = tally.get(tallyRow.dataset.apTallyItem || "") ?? 0;
      left += n;
      const num = tallyRow.querySelector(".ap-tally-count");
      if (num) num.textContent = String(n);
      tallyRow.classList.toggle("ap-tally-zero", n === 0);
    });
    if (tallyTotal) tallyTotal.textContent = itemsLabel(left);
  };

  const applyFilter = () => {
    const query = filter?.value ?? "";
    let visible = 0;
    rows.forEach((row) => {
      const match = nameMatches(row.dataset.apName || "", query);
      row.hidden = !match;
      if (match) visible += 1;
    });
    const filtering = normalize(query) !== "";
    if (shown) {
      shown.textContent = filtering
        ? `Showing ${visible} of ${rows.length}`
        : "";
    }
    if (clear) clear.hidden = !filtering;
  };

  const save = () => {
    if (storage) writePicked(storage, day, Array.from(picked), Date.now());
  };

  rows.forEach((row) => {
    const button = row.querySelector<HTMLElement>(".ap-pick");
    if (!button) return;
    button.addEventListener("click", () => {
      const key = row.dataset.apKey || "";
      if (picked.has(key)) picked.delete(key);
      else picked.add(key);
      save();
      render();
      // Moving the row drops focus; keep it on the button without
      // scrolling, so the page stays where the next name is.
      if (document.activeElement !== button) {
        button.focus({ preventScroll: true });
      }
    });
  });
  filter?.addEventListener("input", applyFilter);
  clear?.addEventListener("click", () => {
    if (filter) {
      filter.value = "";
      filter.focus();
    }
    applyFilter();
  });
  reset?.addEventListener("click", (event) => {
    event.preventDefault();
    picked.clear();
    save();
    render();
  });

  render();
  applyFilter();
}

// ── search box focus ──

function initAutofocus(): void {
  const input = document.querySelector<HTMLInputElement>("[data-ap-autofocus]");
  if (!input || !mediaMatches(POINTER_QUERY)) return;
  if (window.location.hash) return; // the page was opened at a panel
  input.focus({ preventScroll: true });
  const end = input.value.length;
  try {
    input.setSelectionRange(end, end);
  } catch {
    // type=search doesn't take a selection in every browser
  }
}

function init(): void {
  const html = document.documentElement;
  if (html.dataset.apReady) return;
  html.dataset.apReady = "1";

  const storage = safeStorage();
  if (storage) expirePicked(storage);
  initFolds();
  initPickupList(document, storage);
  initAutofocus();
}

if (typeof document !== "undefined") {
  // A module script runs before DOMContentLoaded, so folds are already open
  // on a desktop when the dashboard draws its charts.
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
}
