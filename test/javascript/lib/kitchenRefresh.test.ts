import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  applyRefresh,
  startKitchenRefresh,
} from "../../../app/javascript/lib/kitchenRefresh";
import { tick, useFakeTimers } from "../support/clock";

// the shape of app/views/pizza/tonight/show.html.erb
const page = (orders: string) => `
  <div id="tonight-summary" data-live><span class="pk-count">${orders.length}</span></div>
  <section id="stock"><input id="not-live"></section>
  <section id="pickups" data-live>${orders}</section>`;

const order = (id: number, extra = "") =>
  `<div class="pk-order" id="order-${id}">Order ${id}${extra}
     <details id="move-${id}-details"><summary>Move</summary><select id="move-${id}"><option>6:00p</option></select></details>
   </div>`;

// The refresh polls with setInterval: move fake time forward, don't wait.
let realTimers: () => void;
beforeEach(() => {
  realTimers = useFakeTimers();
});

afterEach(() => {
  realTimers();
  document.body.innerHTML = "";
});

test("swaps every live region for the fresh copy and leaves the rest", () => {
  document.body.innerHTML = page(order(1));
  const stock = document.getElementById("stock");
  const fresh = page(order(1) + order(2, `<span class="pk-new">New</span>`));

  expect(applyRefresh(fresh)).toBe(2);
  expect(document.getElementById("order-2")).not.toBeNull();
  expect(document.querySelector(".pk-new")?.textContent).toBe("New");
  // not live: the same element as before
  expect(document.getElementById("stock")).toBe(stock);
});

test("keeps an open Move to another time open", () => {
  document.body.innerHTML = page(order(1));
  document.getElementById("move-1-details")!.setAttribute("open", "");

  applyRefresh(page(order(1) + order(2)));
  expect(document.getElementById("move-1-details")!.hasAttribute("open")).toBe(
    true
  );
  expect(document.getElementById("move-2-details")!.hasAttribute("open")).toBe(
    false
  );
});

test("doesn't refresh while a field in the list has focus, or the page is empty of live regions", async () => {
  document.body.innerHTML = page(order(1));
  (document.getElementById("move-1") as HTMLSelectElement).focus();
  let fetched = 0;
  const stop = startKitchenRefresh({
    ms: 5,
    fetchPage: () => {
      fetched++;
      return Promise.resolve(page(order(1) + order(2)));
    },
  });
  await tick(30);
  stop();
  expect(fetched).toBe(0);
  expect(document.getElementById("order-2")).toBeNull();

  document.body.innerHTML = "<p>No live regions</p>";
  const noop = startKitchenRefresh({
    ms: 5,
    fetchPage: () => {
      fetched++;
      return Promise.resolve("");
    },
  });
  await tick(20);
  noop();
  expect(fetched).toBe(0);
});

test("refreshes on a timer, and stops once a form is being sent", async () => {
  document.body.innerHTML =
    page(order(1)) + `<form id="f" action="#"><button>Go</button></form>`;
  let fetched = 0;
  const stop = startKitchenRefresh({
    ms: 5,
    fetchPage: () => {
      fetched++;
      return Promise.resolve(page(order(1) + order(2)));
    },
  });
  await tick(30);
  expect(fetched).toBeGreaterThan(0);
  expect(document.getElementById("order-2")).not.toBeNull();

  const form = document.getElementById("f") as HTMLFormElement;
  form.addEventListener("submit", (e) => e.preventDefault());
  form.dispatchEvent(
    new window.Event("submit", { bubbles: true, cancelable: true })
  );
  const after = fetched;
  await tick(30);
  stop();
  expect(fetched).toBe(after);
});
