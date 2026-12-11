import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  PICKED_MAX_AGE_MS,
  expirePicked,
  initPickupList,
  nameMatches,
  normalize,
  pickedKey,
  readPicked,
  revealTarget,
  rowItems,
  syncFolds,
  tallyOpen,
  writePicked,
} from "../../app/javascript/entrypoints/admin_pages";

const DAY = "2026-12-17";
const NOW = Date.UTC(2026, 11, 17, 20);

beforeEach(() => {
  window.localStorage.clear();
  document.body.innerHTML = "";
});
// other test files query the shared document
afterEach(() => {
  document.body.innerHTML = "";
});

test("normalize lowercases, strips accents and squeezes spaces", () => {
  expect(normalize("  Renée   O'Brien ")).toBe("renee o'brien");
});

test("nameMatches needs every word typed, in any order", () => {
  expect(nameMatches("Smith Meg meg@example.com", "meg")).toBe(true);
  expect(nameMatches("Smith Meg meg@example.com", "SMI me")).toBe(true);
  expect(nameMatches("Smith Meg meg@example.com", "meg jones")).toBe(false);
  expect(nameMatches("Smith Meg", "")).toBe(true);
  expect(nameMatches("Smith Meg", "   ")).toBe(true);
  expect(nameMatches("Peña José", "pena jose")).toBe(true);
});

test("picked ticks round-trip per pickup date", () => {
  writePicked(window.localStorage, DAY, ["12", "40"], NOW);
  expect(pickedKey(DAY)).toBe("ap-picked:2026-12-17");
  expect(readPicked(window.localStorage, DAY, NOW)).toEqual(["12", "40"]);
  expect(readPicked(window.localStorage, "2026-12-19", NOW)).toEqual([]);

  writePicked(window.localStorage, DAY, [], NOW);
  expect(window.localStorage.getItem(pickedKey(DAY))).toBeNull();
});

test("ticks older than 14 days read as empty and get swept", () => {
  writePicked(window.localStorage, DAY, ["12"], NOW);
  writePicked(window.localStorage, "2026-12-19", ["7"], NOW + 1000);
  window.localStorage.setItem("ap-picked:broken", "{nope");
  window.localStorage.setItem("something-else", "keep");

  const later = NOW + PICKED_MAX_AGE_MS + 500;
  expect(readPicked(window.localStorage, DAY, later)).toEqual([]);
  expect(readPicked(window.localStorage, "2026-12-19", later)).toEqual(["7"]);

  expect(expirePicked(window.localStorage, later).sort()).toEqual([
    "ap-picked:2026-12-17",
    "ap-picked:broken",
  ]);
  expect(window.localStorage.getItem("something-else")).toBe("keep");
  expect(window.localStorage.getItem(pickedKey("2026-12-19"))).not.toBeNull();
});

test("syncFolds opens wide-only folds on a desktop and shuts them on a phone", () => {
  document.body.innerHTML = `
    <details id="a" data-ap-open="wide"></details>
    <details id="b" data-ap-open="wide" open></details>
    <details id="c" open></details>
    <details id="d"></details>`;
  const open = () =>
    ["a", "b", "c", "d"].map(
      (id) => (document.getElementById(id) as HTMLDetailsElement).open
    );

  syncFolds(document, true);
  expect(open()).toEqual([true, true, true, false]);
  syncFolds(document, false);
  expect(open()).toEqual([false, false, true, false]);
});

test("revealTarget opens the folds around a #hash target", () => {
  document.body.innerHTML = `
    <details id="outer"><details id="inner"><div id="low-credit"></div></details></details>`;

  expect(revealTarget(document, "#nope")).toBeNull();
  expect(revealTarget(document, "")).toBeNull();
  expect(revealTarget(document, "#low-credit")?.id).toBe("low-credit");
  expect((document.getElementById("outer") as HTMLDetailsElement).open).toBe(
    true
  );
  expect((document.getElementById("inner") as HTMLDetailsElement).open).toBe(
    true
  );
});

function pickupPage() {
  document.body.innerHTML = `
    <div data-ap-pickup="${DAY}">
      <input type="search" id="ap-pickup-filter">
      <button type="button" id="ap-pickup-clear" hidden>Clear</button>
      <span id="ap-pickup-shown"></span>
      <span id="ap-pickup-count"></span>
      <a href="#" id="ap-pickup-reset" hidden>Reset</a>
    </div>
    <ul>
      <li class="ap-pickup-row" data-ap-name="Alday Adrian" data-ap-key="1"><button class="ap-pick" aria-pressed="false">Picked up</button></li>
      <li class="ap-pickup-row" data-ap-name="Fritz Kyle" data-ap-key="2"><button class="ap-pick" aria-pressed="false">Picked up</button></li>
      <li class="ap-pickup-row" data-ap-name="Flamm Laura" data-ap-key="3"><button class="ap-pick" aria-pressed="false">Picked up</button></li>
    </ul>`;
  const rows = Array.from(
    document.querySelectorAll<HTMLElement>(".ap-pickup-row")
  );
  const text = (id: string) => document.getElementById(id)?.textContent;
  return { rows, text };
}

test("pickup list filters rows by name as you type", () => {
  const { rows, text } = pickupPage();
  initPickupList(document, window.localStorage, NOW);
  const filter = document.getElementById(
    "ap-pickup-filter"
  ) as HTMLInputElement;
  const clear = document.getElementById("ap-pickup-clear") as HTMLElement;

  expect(rows.map((r) => r.hidden)).toEqual([false, false, false]);
  expect(text("ap-pickup-shown")).toBe("");
  expect(clear.hidden).toBe(true);

  filter.value = "f";
  filter.dispatchEvent(new window.Event("input"));
  expect(rows.map((r) => r.hidden)).toEqual([true, false, false]);
  expect(text("ap-pickup-shown")).toBe("Showing 2 of 3");
  expect(clear.hidden).toBe(false);

  clear.click();
  expect(filter.value).toBe("");
  expect(rows.map((r) => r.hidden)).toEqual([false, false, false]);
  expect(clear.hidden).toBe(true);
});

test("picked-up ticks strike the row, count, persist and reset", () => {
  let page = pickupPage();
  initPickupList(document, window.localStorage, NOW);
  expect(page.text("ap-pickup-count")).toBe("0 of 3 picked up");

  page.rows[1].querySelector<HTMLElement>(".ap-pick")?.click();
  expect(page.rows[1].classList.contains("ap-picked")).toBe(true);
  expect(
    page.rows[1].querySelector(".ap-pick")?.getAttribute("aria-pressed")
  ).toBe("true");
  expect(page.text("ap-pickup-count")).toBe("1 of 3 picked up");
  expect(readPicked(window.localStorage, DAY)).toEqual(["2"]);

  // reload: a fresh page reads the ticks back
  page = pickupPage();
  initPickupList(document, window.localStorage);
  expect(page.rows.map((r) => r.classList.contains("ap-picked"))).toEqual([
    false,
    true,
    false,
  ]);
  const reset = document.getElementById("ap-pickup-reset") as HTMLElement;
  expect(reset.hidden).toBe(false);

  // tapping again unticks
  page.rows[1].querySelector<HTMLElement>(".ap-pick")?.click();
  expect(page.text("ap-pickup-count")).toBe("0 of 3 picked up");

  page.rows[0].querySelector<HTMLElement>(".ap-pick")?.click();
  reset.click();
  expect(page.text("ap-pickup-count")).toBe("0 of 3 picked up");
  expect(readPicked(window.localStorage, DAY)).toEqual([]);
  expect(reset.hidden).toBe(true);
});

test("pickup list works without storage (private mode)", () => {
  const page = pickupPage();
  initPickupList(document, null);
  page.rows[0].querySelector<HTMLElement>(".ap-pick")?.click();
  expect(page.text("ap-pickup-count")).toBe("1 of 3 picked up");
});

// The page as app/admin/pickup_day.rb writes it: open rows, the tally, and
// an empty Picked up section.
function sortedPickupPage() {
  document.body.innerHTML = `
    <div data-ap-pickup="${DAY}">
      <input type="search" id="ap-pickup-filter">
      <span id="ap-pickup-count"></span>
      <a href="#" id="ap-pickup-reset" hidden>Reset</a>
    </div>
    <ul id="pickup-rows">
      <li class="ap-pickup-row" data-ap-name="Alday Adrian" data-ap-key="1" data-ap-items='{"Classic":2,"Rye":1}'><button class="ap-pick" aria-pressed="false">Picked up</button></li>
      <li class="ap-pickup-row" data-ap-name="Fritz Kyle" data-ap-key="2" data-ap-items='{"Classic":1}'><button class="ap-pick" aria-pressed="false">Picked up</button></li>
      <li class="ap-pickup-row" data-ap-name="Flamm Laura" data-ap-key="3" data-ap-items='{"Rye":3}'><button class="ap-pick" aria-pressed="false">Picked up</button></li>
    </ul>
    <p id="ap-pickup-all-done" hidden>Everyone has picked up.</p>
    <div id="pickup-tally">
      <span id="ap-tally-total">7 items</span>
      <ul>
        <li data-ap-tally-item="Classic"><span>Classic</span><strong class="ap-tally-count">3</strong></li>
        <li data-ap-tally-item="Rye"><span>Rye</span><strong class="ap-tally-count">4</strong></li>
      </ul>
    </div>
    <div id="pickup-done-section" hidden>
      <span id="ap-picked-count">0</span>
      <ul id="pickup-done"></ul>
    </div>`;
  const byKey = (key: string) =>
    document.querySelector<HTMLElement>(
      `[data-ap-key="${key}"]`
    ) as HTMLElement;
  const keysIn = (id: string) =>
    Array.from(
      document.querySelectorAll<HTMLElement>(`#${id} .ap-pickup-row`)
    ).map((row) => row.dataset.apKey);
  const tally = () =>
    Array.from(
      document.querySelectorAll<HTMLElement>("[data-ap-tally-item]")
    ).map(
      (li) =>
        `${li.dataset.apTallyItem}:${li.querySelector(".ap-tally-count")?.textContent}${li.classList.contains("ap-tally-zero") ? " (done)" : ""}`
    );
  const el = (id: string) => document.getElementById(id) as HTMLElement;
  const pick = (key: string) =>
    byKey(key).querySelector<HTMLElement>(".ap-pick")?.click();
  return { byKey, keysIn, tally, el, pick };
}

test("a picked-up row drops to the Picked up section, in name order, and comes back when unticked", () => {
  const page = sortedPickupPage();
  initPickupList(document, window.localStorage, NOW);
  expect(page.keysIn("pickup-rows")).toEqual(["1", "2", "3"]);
  expect(page.el("pickup-done-section").hidden).toBe(true);

  page.pick("3");
  page.pick("1");
  expect(page.keysIn("pickup-rows")).toEqual(["2"]);
  expect(page.keysIn("pickup-done")).toEqual(["1", "3"]);
  expect(page.el("pickup-done-section").hidden).toBe(false);
  expect(page.el("ap-picked-count").textContent).toBe("2");
  // focus stays on the button that was tapped
  expect(document.activeElement).toBe(
    page.byKey("1").querySelector(".ap-pick")
  );

  page.pick("1");
  expect(page.keysIn("pickup-rows")).toEqual(["1", "2"]);
  expect(page.keysIn("pickup-done")).toEqual(["3"]);
});

test("Still to pick up counts only the rows not picked up", () => {
  const page = sortedPickupPage();
  initPickupList(document, window.localStorage, NOW);
  expect(page.tally()).toEqual(["Classic:3", "Rye:4"]);
  expect(page.el("ap-tally-total").textContent).toBe("7 items");

  page.pick("1");
  expect(page.tally()).toEqual(["Classic:1", "Rye:3"]);
  expect(page.el("ap-tally-total").textContent).toBe("4 items");

  page.pick("3");
  expect(page.tally()).toEqual(["Classic:1", "Rye:0 (done)"]);
  expect(page.el("ap-tally-total").textContent).toBe("1 item");

  page.pick("2");
  expect(page.tally()).toEqual(["Classic:0 (done)", "Rye:0 (done)"]);
  expect(page.el("pickup-rows").hidden).toBe(true);
  expect(page.el("ap-pickup-all-done").hidden).toBe(false);

  page.pick("3");
  expect(page.tally()).toEqual(["Classic:0 (done)", "Rye:3"]);
  expect(page.el("pickup-rows").hidden).toBe(false);
  expect(page.el("ap-pickup-all-done").hidden).toBe(true);
});

test("ticks saved earlier sort the page and the tally on load", () => {
  writePicked(window.localStorage, DAY, ["2"], NOW);
  const page = sortedPickupPage();
  initPickupList(document, window.localStorage, NOW);
  expect(page.keysIn("pickup-rows")).toEqual(["1", "3"]);
  expect(page.keysIn("pickup-done")).toEqual(["2"]);
  expect(page.tally()).toEqual(["Classic:2", "Rye:4"]);
});

test("rowItems reads a row's items and shrugs at junk", () => {
  const row = document.createElement("li");
  row.dataset.apItems = '{"Classic":2,"Odd":"x"}';
  expect(rowItems(row)).toEqual({ Classic: 2 });
  row.dataset.apItems = "nope";
  expect(rowItems(row)).toEqual({});
  row.dataset.apItems = "[1,2]";
  expect(rowItems(row)).toEqual({});
  expect(tallyOpen([row], new Set())).toEqual(new Map());
});
