import { afterEach, beforeEach, expect, mock, test } from "bun:test";
import {
  act,
  cleanup,
  render,
  screen,
  waitFor,
  within,
} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import React from "react";

import type { PreorderResponse } from "../../../app/javascript/types/api";
import { parse, shortTime } from "../../../app/javascript/lib/dates";
import { SettingsContext } from "menu/Contexts";
import {
  chipState,
  editTotal,
  freeUp,
  joinAnd,
  numberWord,
  orderTotals,
  pieCredits,
  pieDollars,
} from "menu/pizza/logic";

// Pizza night, Thursday 12/10: 6:00–6:30 in 10-minute slots of 2 (#449, #489)
function pizzaJson(
  overrides: Partial<PreorderResponse["menu"] & object> = {}
): PreorderResponse {
  return {
    menu: {
      id: 9,
      name: "Pizza Mazone",
      menuNote: null,
      opensAt: null,
      maxPerOrder: 2,
      isCurrent: true,
      notOpenYet: false,
      orderingClosed: false,
      orderingStatus: "open",
      inService: false,
      serviceNote: null,
      serviceCutoffMinutes: 5,
      adminCanOrder: false,
      ...overrides,
    },
    pickupDays: [
      {
        id: 40,
        pickupAt: "2099-12-10T18:00:00-05:00",
        pickupEndAt: "2099-12-10T18:30:00-05:00",
        orderDeadlineAt: "2099-12-10T16:00:00-05:00",
        slotMinutes: 10,
        slotCapacity: 2,
        orderingClosed: false,
        inService: false,
        slots: [
          {
            at: "2099-12-10T18:00:00-05:00",
            remaining: 0,
            bookable: true,
            closesAt: null,
          },
          {
            at: "2099-12-10T18:10:00-05:00",
            remaining: 1,
            bookable: true,
            closesAt: null,
          },
          {
            at: "2099-12-10T18:20:00-05:00",
            remaining: 2,
            bookable: true,
            closesAt: null,
          },
        ],
      },
    ],
    modifiers: [
      {
        id: 1,
        name: "Pepperoni",
        price: 3,
        available: true,
        limitPeriod: "night",
        limit: 3,
        remaining: 1,
        pickupDays: [{ id: 40, remaining: 1 }],
      },
      {
        id: 2,
        name: "Extra basil",
        price: 0,
        available: true,
        limitPeriod: null,
        limit: null,
        remaining: null,
        pickupDays: [{ id: 40, remaining: null }],
      },
      {
        id: 3,
        name: "Olives",
        price: 4,
        available: false,
        limitPeriod: null,
        limit: null,
        remaining: null,
        pickupDays: [{ id: 40, remaining: null }],
      },
    ],
    items: [
      {
        id: 100,
        name: "Plain Red",
        description: '18" red pie',
        price: 30,
        credits: 4,
        creditValue: 7.5,
        vegan: false,
        available: true,
        image: null,
        modifierIds: [1, 2, 3],
        pickupDays: [{ id: 40, remaining: null }],
      },
      {
        id: 101,
        name: "Sweet & Spicy",
        description: "Hot honey",
        price: 30,
        credits: 4,
        creditValue: 7.5,
        vegan: true,
        available: true,
        image: null,
        modifierIds: [2],
        pickupDays: [{ id: 40, remaining: null }],
      },
      {
        id: 102,
        name: "Carrot Cream",
        description: null,
        price: 30,
        credits: 4,
        creditValue: 7.5,
        vegan: false,
        available: false,
        image: null,
        modifierIds: [],
        pickupDays: [{ id: 40, remaining: null }],
      },
    ],
    myOrders: [],
    member: null,
    placedOrder: null,
    cancelledOrderId: null,
    contactEmail: "orders@example.com",
    logo: "/assets/pizza-mazone-logo.png",
  };
}

const member = {
  firstName: "Laura",
  email: "laura@example.com",
  hasPhone: true,
  credits: 10,
  canPayWithCredits: true,
  freePizza: false,
};

const placed = (paidWith: "card" | "credits" | "comp") => ({
  id: 77,
  pickupSlotAt: "2099-12-10T18:20:00-05:00",
  comments: "light on the sauce",
  stripeReceiptUrl: null,
  editableUntil: null,
  stripeChargeAmount: paidWith === "card" ? 63 : null,
  email: "pizza@example.com",
  paidWith,
  credits: paidWith === "credits" ? 9 : 0,
  items: [
    { name: "Plain Red + Pepperoni", quantity: 1, price: 33, credits: 5 },
    { name: "Sweet & Spicy", quantity: 1, price: 30, credits: 4 },
  ],
});

let response = pizzaJson();
let postResult: () => Promise<unknown> = () =>
  Promise.resolve({ data: { ...response, placedOrder: placed("card") } });
const postMock = mock((_url: string, _body: unknown) => postResult());
let putResult: () => Promise<unknown> = () =>
  Promise.resolve({ data: response });
const putMock = mock((_url: string, _body: unknown) => putResult());

mock.module("axios", () => ({
  default: Object.assign(mock(), {
    get: mock(() => Promise.resolve({ data: response })),
    post: postMock,
    put: putMock,
  }),
}));

const onData = mock((_data: PreorderResponse) => {});
const onRefresh = mock(() => {});

async function renderTab(data = response) {
  const { default: PizzaTab } = await import("menu/PizzaTab");
  return render(
    <SettingsContext.Provider value={{ onRefresh }}>
      <PizzaTab data={data} onData={onData} />
    </SettingsContext.Provider>
  );
}

const slot = (time: string) =>
  screen.getByTestId(
    `slot-2099-12-10T18:${time}:00-05:00`
  ) as HTMLButtonElement;
const more = (name: string) =>
  screen.getByRole<HTMLButtonElement>("button", { name: `One more ${name}` });
const chip = (pie: HTMLElement, name: RegExp) =>
  within(pie).getByRole<HTMLButtonElement>("button", { name });

beforeEach(() => {
  response = pizzaJson();
  postResult = () =>
    Promise.resolve({ data: { ...response, placedOrder: placed("card") } });
  postMock.mockClear();
  putResult = () => Promise.resolve({ data: response });
  putMock.mockClear();
  onData.mockClear();
  onRefresh.mockClear();
});
afterEach(cleanup);

test("pie credits, chip states and number words", () => {
  const { items, modifiers } = pizzaJson();
  const pie = (modifierIds: number[]) => ({ key: 1, itemId: 100, modifierIds });
  expect(pieCredits(pie([]), items, modifiers)).toBe(4);
  expect(pieCredits(pie([1]), items, modifiers)).toBe(5); // $3 at $7.50 a credit
  expect(pieCredits(pie([1, 3]), items, modifiers)).toBe(5); // $7 → 1 credit
  const [pepperoni, , olives] = modifiers;
  expect(chipState(olives, pie([]), [], 40).sub).toBe("Out tonight");
  expect(chipState(pepperoni, pie([]), [], 40).sub).toBe("+$3 · 1 left!");
  const taken = { key: 2, itemId: 100, modifierIds: [1] };
  expect(chipState(pepperoni, pie([]), [taken], 40).sub).toBe("All taken");
  // an order being edited held olives on one pie before they were 86'd
  expect(chipState(olives, pie([]), [], 40, 1)).toMatchObject({
    disabled: false,
    crossedOut: false,
    sub: "Out tonight · 1 on your order",
  });
  const withOlives = { key: 2, itemId: 100, modifierIds: [3] };
  expect(chipState(olives, pie([]), [withOlives], 40, 1).disabled).toBe(true);
  expect(numberWord(2)).toBe("two");
  expect(numberWord(10)).toBe("ten");
  expect(joinAnd(["Thu", "Sat"])).toBe("Thu & Sat");
});

// Codex review on #501: a card edit prices the pies already on the order at
// what was paid for them, as the server does (reject_adding_to_paid_order!)
test("a card edit keeps what was paid for the pies it already had", () => {
  const { items, modifiers } = pizzaJson();
  const risen = items.map((i) => (i.id === 100 ? { ...i, price: 35 } : i));
  const pie = (key: number, itemId: number, modifierIds: number[]) => ({
    key,
    itemId,
    modifierIds,
  });
  const paidFor = [{ itemId: 100, modifierIds: [1, 2], price: 33 }];

  // the same pie (toppings in any order) at the $33 paid, not $38 now
  expect(editTotal([pie(1, 100, [2, 1])], risen, modifiers, paidFor)).toBe(33);
  // other toppings make it a new pie, at today's price
  expect(editTotal([pie(1, 100, [1])], risen, modifiers, paidFor)).toBe(38);
  // a second pie like it is priced the same as the one already paid for
  expect(
    editTotal([pie(1, 100, [1, 2]), pie(2, 101, [])], risen, modifiers, paidFor)
  ).toBe(63);
  // nothing paid for: today's prices
  expect(editTotal([pie(1, 100, [1, 2])], risen, modifiers, [])).toBe(38);
});

// Dollars in floats pick up a stray fraction of a cent (4.35 + 2.10 is
// 6.449999999999999), which went to the server as the price, and could make
// an unchanged card edit read as more than was paid (1.10 + 2.20 > 3.30).
test("pie and order dollars are whole cents", () => {
  const { items, modifiers } = pizzaJson();
  const priced = items.map((i) => (i.id === 100 ? { ...i, price: 4.35 } : i));
  const topped = modifiers.map((m) => (m.id === 1 ? { ...m, price: 2.1 } : m));
  const pie = { key: 1, itemId: 100, modifierIds: [1] };
  expect(pieDollars(pie, priced, topped)).toBe(6.45);
  expect(orderTotals([pie, { ...pie, key: 2 }], priced, topped).dollars).toBe(
    12.9
  );

  const cheap = items.map((i) => (i.id === 100 ? { ...i, price: 1.1 } : i));
  const cheapTop = modifiers.map((m) =>
    m.id === 1 ? { ...m, price: 2.2 } : m
  );
  const total = editTotal([pie], cheap, cheapTop, []);
  expect(total).toBe(3.3);
  expect(total > 3.3).toBe(false); // OrderForm: overPaid is total > paid
});

test("shows the week's pies and the oven note", async () => {
  await renderTab();
  const showcase = screen.getByTestId("pizza-showcase");
  expect(showcase.textContent).toContain("Plain Red");
  expect(showcase.textContent).toContain("Vegan");
  expect(showcase.textContent).toContain("$30 a pie. Toppings extra.");
  // no chef's name in the member copy
  const oven = screen.getByText(/We bake two pies every ten minutes/);
  expect(oven.textContent).toMatch(
    /timed to your pickup\. Please come at your time\.$/
  );
  expect(document.body.textContent).not.toContain("cooling");
  expect(document.body.textContent).not.toContain("isn't out yet");
});

test("the purple band holds the shared Title: name and pickup schedule", async () => {
  await renderTab();
  const band = screen.getByTestId("pizza-band");
  expect(getComputedStyle(band).backgroundColor).toBe("rgb(53, 44, 99)");
  expect(getComputedStyle(band).color).toBe("rgb(255, 255, 255)");
  const heading = screen.getByRole("heading", { level: 2 });
  expect(heading.id).toBe("pizza-menu-name");
  expect(heading.textContent).toBe("Pizza Mazone");
  const schedule = document.getElementById("pizza-deadline")!;
  expect(schedule.textContent).toContain(
    `pickup after ${shortTime(parse("2099-12-10T18:00:00-05:00"))}`
  );
  expect(schedule.textContent).toContain("order by");
  expect(document.body.textContent).not.toContain("this week.");
  expect(document.getElementById("menu-name")).toBeNull();
  expect(band.contains(heading)).toBe(true);
  expect(band.contains(schedule)).toBe(true);
  // no note, no empty note box
  expect(screen.queryByTestId("pizza-note")).toBeNull();
});

test("the week's description sits inside the purple band, under the schedule (#611)", async () => {
  await renderTab({
    ...response,
    menu: { ...response.menu!, menuNote: "Weekly pizza takeout by Ez." },
  });
  const band = screen.getByTestId("pizza-band");
  const note = screen.getByTestId("pizza-note");
  expect(band.contains(note)).toBe(true);
  expect(note.textContent).toContain("Weekly pizza takeout by Ez.");
  expect(note.getAttribute("data-whats-new")).toBe("pizza-note-in-band");
  // once, and after the schedule
  expect(document.querySelectorAll(".bakers-note")).toHaveLength(1);
  const schedule = document.getElementById("pizza-deadline")!;
  expect(
    schedule.compareDocumentPosition(note) & Node.DOCUMENT_POSITION_FOLLOWING
  ).toBeTruthy();
});

test("time first: pies stay locked until a time is picked", async () => {
  const user = userEvent.setup();
  await renderTab();

  expect(screen.getByTestId("pizza-pies-locked").textContent).toContain(
    "Pick a time first. Then choose up to two pies for it."
  );
  expect(screen.queryByRole("button", { name: /One more/ })).toBeNull();
  expect(slot("00").disabled).toBe(true);
  // one circle per spot: filled booked, empty open
  const dots = (time: string) =>
    Array.from(slot(time).querySelectorAll("circle")).map((c) =>
      c.getAttribute("data-booked") === "true" ? "●" : "○"
    );
  expect(dots("00")).toEqual(["●", "●"]);
  expect(dots("10")).toEqual(["●", "○"]);
  expect(dots("20")).toEqual(["○", "○"]);
  expect(slot("00").getAttribute("aria-label")).toBe(
    `${shortTime(parse("2099-12-10T18:00:00-05:00"))}, full`
  );
  expect(slot("10").getAttribute("aria-label")).toBe(
    `${shortTime(parse("2099-12-10T18:10:00-05:00"))}, 1 of 2 spots open`
  );
  expect(slot("10").textContent).not.toContain("left");
  expect(screen.getByTestId("slot-key").textContent).toContain("open");
  expect(screen.getByTestId("slot-key").textContent).toContain("booked");
  // the key comes before the times, not after
  const times = screen.getByRole("radiogroup", { name: "Pickup time" });
  expect(
    screen.getByTestId("slot-key").compareDocumentPosition(times) &
      Node.DOCUMENT_POSITION_FOLLOWING
  ).toBeTruthy();

  const action = within(screen.getByTestId("pizza-bar")).getByRole("button");
  expect(action.textContent).toBe("Pick a time");

  await user.click(slot("20"));
  expect(screen.getByTestId("pizza-room").textContent).toContain(
    `fits up to 2 pies`
  );
  expect(
    within(screen.getByTestId("pizza-bar")).getByRole("button").textContent
  ).toBe("Pick your pies");
  // switched off tonight: no stepper
  expect(screen.getByTestId("pizza-102").textContent).toContain("Sold out");
  expect(screen.queryByRole("button", { name: "One more Carrot Cream" })).toBe(
    null
  );
});

test("tapping a pie up top takes you to picking a time", async () => {
  const user = userEvent.setup();
  const scrolled: Element[] = [];
  const proto = window.Element.prototype;
  const original = proto.scrollIntoView;
  proto.scrollIntoView = function (this: Element) {
    scrolled.push(this);
  };
  try {
    await renderTab();
    const showcase = screen.getByTestId("pizza-showcase");
    await user.click(
      within(showcase).getByRole("button", { name: /Plain Red/ })
    );
    const step1 = screen.getByRole("heading", {
      name: "1 · Pick your pickup time",
    });
    expect(scrolled).toContain(step1);
    expect(document.activeElement).toBe(step1);
  } finally {
    proto.scrollIntoView = original;
  }
});

test("before orders open the pies up top aren't buttons", async () => {
  response = {
    ...pizzaJson(),
    menu: {
      ...pizzaJson().menu!,
      orderingStatus: "opens_with_weekly_menu",
      adminCanOrder: false,
    },
  };
  await renderTab();
  const showcase = screen.getByTestId("pizza-showcase");
  expect(within(showcase).queryAllByRole("button")).toHaveLength(0);
  expect(showcase.textContent).toContain("Plain Red");
});

test("each pie's description shows in the form, two lines then more", async () => {
  const user = userEvent.setup();
  // jsdom has no layout: pretend every description runs past two lines.
  // Shadow Element's getters on HTMLElement, then delete them after.
  const proto = window.HTMLElement.prototype;
  Object.defineProperty(proto, "scrollHeight", {
    configurable: true,
    get: () => 80,
  });
  Object.defineProperty(proto, "clientHeight", {
    configurable: true,
    get: () => 40,
  });
  try {
    await renderTab();
    await user.click(slot("20"));
    const plain = screen.getByTestId("pizza-100");
    const description = within(plain).getByTestId("pie-description");
    expect(description.textContent).toContain('18" red pie');
    // no description, no box
    expect(
      within(screen.getByTestId("pizza-102")).queryByTestId("pie-description")
    ).toBeNull();

    const toggle = within(description).getByRole("button", { name: "more" });
    expect(toggle.getAttribute("aria-expanded")).toBe("false");
    await user.click(toggle);
    const less = within(description).getByRole("button", { name: "less" });
    expect(less.getAttribute("aria-expanded")).toBe("true");
    await user.click(less);
    expect(
      within(description).getByRole("button", { name: "more" })
    ).toBeTruthy();
  } finally {
    delete (proto as { scrollHeight?: number }).scrollHeight;
    delete (proto as { clientHeight?: number }).clientHeight;
  }
});

test("a short description has no more button", async () => {
  const user = userEvent.setup();
  await renderTab();
  await user.click(slot("20"));
  const description = within(screen.getByTestId("pizza-100")).getByTestId(
    "pie-description"
  );
  expect(within(description).queryByRole("button")).toBeNull();
});

test("the stepper is capped by the time's room, and says why", async () => {
  const user = userEvent.setup();
  await renderTab();

  await user.click(slot("10"));
  expect(screen.getByTestId("pizza-room").textContent).toContain("fits 1 pie");
  await user.click(more("Plain Red"));
  expect(more("Plain Red").disabled).toBe(true);
  expect(more("Sweet & Spicy").disabled).toBe(true);
  expect(screen.getByTestId("pizza-cap").textContent).toBe(
    "Your time fits one pie."
  );

  await user.click(slot("20"));
  await user.click(more("Sweet & Spicy"));
  expect(more("Plain Red").disabled).toBe(true);
  expect(screen.getByTestId("pizza-cap").textContent).toBe("2 pies per order.");

  // back to a one-pie time drops the second pie
  await user.click(slot("10"));
  expect(
    screen.getByTestId("pizza-101").querySelector("output")!.textContent
  ).toBe("0");
  expect(
    screen.getByTestId("pizza-100").querySelector("output")!.textContent
  ).toBe("1");
});

test("toppings are per pie, with stock and 86'd ones crossed out", async () => {
  const user = userEvent.setup();
  await renderTab();

  await user.click(slot("20"));
  await user.click(more("Plain Red"));
  await user.click(more("Plain Red"));
  const plain = screen.getByTestId("pizza-100");
  expect(plain.textContent).toContain("Toppings for pie 1");
  expect(plain.textContent).toContain("Toppings for pie 2");

  const [pie1, pie2] = within(plain).getAllByTestId("pie-toppings");
  expect(chip(pie1, /Olives/).disabled).toBe(true);
  expect(chip(pie1, /Olives/).textContent).toContain("Out tonight");
  expect(chip(pie1, /Pepperoni/).textContent).toContain("1 left!");

  const offText = chip(pie1, /Pepperoni/).textContent;
  await user.click(chip(pie1, /Pepperoni/));
  expect(chip(pie1, /Pepperoni/).getAttribute("aria-pressed")).toBe("true");
  // picking a chip doesn't change its text, so its width stays put
  expect(chip(pie1, /Pepperoni/).textContent).toBe(offText!);
  expect(chip(pie2, /Pepperoni/).disabled).toBe(true);
  expect(chip(pie2, /Pepperoni/).textContent).toContain("All taken");

  // Sweet & Spicy only offers its own toppings
  await user.click(
    screen.getAllByRole("button", { name: "One less Plain Red" })[0]
  );
  await user.click(more("Sweet & Spicy"));
  expect(screen.getByTestId("pizza-101").textContent).not.toContain(
    "Pepperoni"
  );
  expect(screen.getByTestId("pizza-bar").textContent).toContain("$63.00");
});

test("a guest pays by card, with no credits option", async () => {
  const user = userEvent.setup();
  await renderTab();

  expect(screen.queryByRole("radiogroup", { name: "Pay with" })).toBeNull();
  await user.click(slot("20"));
  await user.click(more("Plain Red"));
  const plain = screen.getByTestId("pizza-100");
  await user.click(within(plain).getByRole("button", { name: /Pepperoni/ }));
  await user.click(more("Sweet & Spicy"));
  const note = screen.getByLabelText<HTMLTextAreaElement>(/Note for us/);
  expect(note.placeholder).toBe("e.g. allergies");
  expect(document.body.textContent).not.toMatch(/Ezra|basil\./);
  await user.type(note, "light on the sauce");

  // the form says what's missing, inline
  await user.type(screen.getByTestId("payment-element"), "4242");
  const pay = screen.getByRole<HTMLButtonElement>("button", {
    name: "Charge credit card $63.00",
  });
  await waitFor(() => expect(pay.disabled).toBe(false));
  await act(async () => {
    await user.click(pay);
  });
  expect(screen.getByTestId("pizza-error").textContent).toBe("Enter your name");
  expect(postMock).not.toHaveBeenCalled();

  await user.type(screen.getByLabelText("First Name"), "Pizza");
  await user.type(screen.getByLabelText("Last Name"), "Fan");
  await user.type(screen.getByLabelText("Email"), "pizza@example.com");
  await user.type(screen.getByLabelText("Phone"), "410-555-0100");
  await act(async () => {
    await user.click(pay);
  });

  await waitFor(() => expect(postMock).toHaveBeenCalledTimes(1));
  const [url, body] = postMock.mock.calls[0];
  expect(url).toBe("/orders.json");
  expect(body).toMatchObject({
    menuId: 9,
    pickupSlotAt: "2099-12-10T18:20:00-05:00",
    comments: "light on the sauce",
    price: 63,
    firstName: "Pizza",
    email: "pizza@example.com",
    phone: "410-555-0100",
    confirmationTokenId: "ctoken_test",
    cart: [
      { itemId: 100, quantity: 1, pickupDayId: 40, modifierIds: [1] },
      { itemId: 101, quantity: 1, pickupDayId: 40, modifierIds: [] },
    ],
  });
  expect(body).not.toHaveProperty("payWith");

  const confirmation = await screen.findByTestId("pizza-confirmation");
  expect(confirmation.textContent).toContain("We've got your order!");
  expect(confirmation.textContent).toContain(
    `at ${shortTime(parse("2099-12-10T18:20:00-05:00"))}`
  );
  expect(confirmation.textContent).toContain("Paid $63.00 by card.");
  expect(onData).toHaveBeenCalledTimes(1);
  expect(onRefresh).not.toHaveBeenCalled();

  // a fresh form for another time
  await user.click(screen.getByRole("button", { name: "Place another order" }));
  expect(screen.queryByTestId("pizza-confirmation")).toBeNull();
  expect(screen.getByTestId("pizza-pies-locked")).toBeTruthy();
});

test("with credits for pizza switched off, a member with credits pays by card", async () => {
  response = {
    ...pizzaJson(),
    member: { ...member, canPayWithCredits: false },
  };
  await renderTab();

  expect(screen.queryByRole("radiogroup", { name: "Pay with" })).toBeNull();
  expect(screen.getByText("$30 a pie. Toppings extra.")).toBeTruthy();
  expect(document.body.textContent).not.toContain("credits");
});

test("a member can pay with credits", async () => {
  response = { ...pizzaJson(), member };
  postResult = () =>
    Promise.resolve({ data: { ...response, placedOrder: placed("credits") } });
  const user = userEvent.setup();
  await renderTab();

  const payWith = screen.getByRole("radiogroup", { name: "Pay with" });
  expect(within(payWith).getAllByRole("radio")[0].textContent).toContain(
    "You have 10"
  );
  expect(
    screen.getByText("$30 or 4 credits a pie. Toppings extra.")
  ).toBeTruthy();

  await user.click(slot("20"));
  await user.click(more("Plain Red"));
  await user.click(
    within(screen.getByTestId("pizza-100")).getByRole("button", {
      name: /Pepperoni/,
    })
  );
  await user.click(more("Sweet & Spicy"));
  // 4 + 1 for the pepperoni, + 4
  expect(within(payWith).getAllByRole("radio")[0].textContent).toContain(
    "9 credits"
  );
  expect(screen.getByTestId("pizza-bar").textContent).toContain("9 credits");
  expect(screen.queryByLabelText("First Name")).toBeNull();

  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Place order" }));
  });
  await waitFor(() => expect(postMock).toHaveBeenCalledTimes(1));
  const [, body] = postMock.mock.calls[0];
  expect(body).toMatchObject({ payWith: "credits", menuId: 9 });
  expect(body).not.toHaveProperty("email");
  expect(body).not.toHaveProperty("price");

  const confirmation = await screen.findByTestId("pizza-confirmation");
  expect(confirmation.textContent).toContain("Paid with 9 credits.");
  expect(onRefresh).toHaveBeenCalledTimes(1);
});

test("a member with free pizza orders on the house", async () => {
  response = { ...pizzaJson(), member: { ...member, freePizza: true } };
  postResult = () =>
    Promise.resolve({ data: { ...response, placedOrder: placed("comp") } });
  const user = userEvent.setup();
  await renderTab();

  const payWith = screen.getByRole("radiogroup", { name: "Pay with" });
  const comp = screen.getByTestId("pizza-pay-comp");
  expect(comp.getAttribute("aria-checked")).toBe("true");
  expect(within(payWith).getAllByRole("radio")).toHaveLength(3);

  await user.click(slot("20"));
  await user.click(more("Plain Red"));
  expect(screen.getByTestId("pizza-bar").textContent).toContain("On the house");

  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Place order" }));
  });
  await waitFor(() => expect(postMock).toHaveBeenCalledTimes(1));
  const [, body] = postMock.mock.calls[0];
  expect(body).toMatchObject({ payWith: "comp", menuId: 9 });
  expect(body).not.toHaveProperty("price");

  const confirmation = await screen.findByTestId("pizza-confirmation");
  expect(confirmation.textContent).toContain("On the house. Nothing to pay.");
});

test("a member short on credits is told so", async () => {
  response = { ...pizzaJson(), member: { ...member, credits: 3 } };
  const user = userEvent.setup();
  await renderTab();
  await user.click(slot("20"));
  await user.click(more("Plain Red"));
  const action = screen.getByRole<HTMLButtonElement>("button", {
    name: "Not enough credits",
  });
  expect(action.disabled).toBe(true);

  // a card still works
  await user.click(screen.getAllByRole("radio", { name: /Card/ })[0]);
  expect(
    screen.getByRole("button", { name: /Charge credit card \$30\.00/ })
  ).toBeTruthy();
});

test("the server's refusal shows inline", async () => {
  response = { ...pizzaJson(), member };
  postResult = () =>
    Promise.reject(
      Object.assign(new Error("422"), {
        response: { status: 422, data: { message: "Pepperoni is sold out" } },
      })
    );
  // setupTests installs one alert mock for every file, so calls from other
  // files can already be on it; give this test its own.
  const originalAlert = window.alert;
  const alertSpy = mock(() => {});
  window.alert = globalThis.alert = alertSpy;
  const user = userEvent.setup();
  await renderTab();
  await user.click(slot("20"));
  await user.click(more("Plain Red"));
  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Place order" }));
  });
  expect((await screen.findByTestId("pizza-error")).textContent).toBe(
    "Couldn't place your order: Pepperoni is sold out"
  );
  expect(alertSpy).not.toHaveBeenCalled();
  window.alert = globalThis.alert = originalAlert;
});

test("before the week's menu goes out: the pies, and when orders open", async () => {
  response = pizzaJson({ orderingStatus: "opens_with_weekly_menu" });
  await renderTab();
  expect(screen.getByTestId("pizza-showcase")).toBeTruthy();
  expect(screen.getByTestId("pizza-status").textContent).toBe(
    "Orders open when this week's menu goes out."
  );
  expect(screen.queryByText("1 · Pick your pickup time")).toBeNull();
});

test("an admin can order before it opens", async () => {
  response = pizzaJson({
    orderingStatus: "opens_with_weekly_menu",
    adminCanOrder: true,
  });
  await renderTab();
  expect(screen.getByText(/Staff preview/)).toBeTruthy();
  expect(screen.getByText("1 · Pick your pickup time")).toBeTruthy();
  // the "Orders open when…" line is for people who can't order yet
  expect(screen.queryByTestId("pizza-status")).toBeNull();
  expect(document.body.textContent).not.toContain("Orders open when");

  // a customer on the same menu still sees it
  cleanup();
  response = pizzaJson({ orderingStatus: "opens_with_weekly_menu" });
  await renderTab();
  expect(screen.getByTestId("pizza-status").textContent).toBe(
    "Orders open when this week's menu goes out."
  );
  expect(screen.queryByText("1 · Pick your pickup time")).toBeNull();
  expect(screen.queryByText(/Staff preview/)).toBeNull();
});

test("closed: Title's closed box in the band says it, once", async () => {
  response = pizzaJson({ orderingStatus: "closed" });
  response.pickupDays[0].orderDeadlineAt = "2020-12-10T16:00:00-05:00";
  response.pickupDays[0].orderingClosed = true;
  await renderTab();
  const closed = document.getElementById("pizza-past-deadline")!;
  expect(closed.textContent).toContain("Ordering is closed for this menu");
  expect(screen.getByTestId("pizza-band").contains(closed)).toBe(true);
  expect(screen.queryByTestId("pizza-status")).toBeNull();
  expect(document.body.textContent).not.toContain(
    "Ordering is closed for this week's pizza."
  );
  expect(screen.queryByText("1 · Pick your pickup time")).toBeNull();
});

test("a member's booked orders", async () => {
  response = {
    ...pizzaJson(),
    member,
    myOrders: [
      {
        id: 5,
        pickupSlotAt: "2099-12-10T18:10:00-05:00",
        comments: null,
        stripeChargeAmount: null,
        pickupDayId: 40,
        paidWith: "credits",
        credits: 4,
        editable: true,
        editableUntil: null,
        cancellable: true,
        items: [
          {
            name: "Plain Red",
            itemId: 100,
            quantity: 1,
            price: 30,
            modifierIds: [],
          },
        ],
      },
    ],
  };
  await renderTab();
  const booked = screen.getByTestId("pizza-booked");
  expect(booked.textContent).toContain("You're booked");
  expect(booked.textContent).toContain(
    `${shortTime(parse("2099-12-10T18:10:00-05:00"))}: Plain Red · 4 credits`
  );
});

test("several pickup days: a closed one can't be picked", async () => {
  const data = pizzaJson();
  data.pickupDays = [
    { ...data.pickupDays[0], orderingClosed: true },
    {
      ...data.pickupDays[0],
      id: 41,
      pickupAt: "2099-12-12T17:00:00-05:00",
      pickupEndAt: "2099-12-12T17:20:00-05:00",
      orderDeadlineAt: "2099-12-12T15:00:00-05:00",
      orderingClosed: false,
      inService: false,
      slots: [
        {
          at: "2099-12-12T17:00:00-05:00",
          remaining: 2,
          bookable: true,
          closesAt: null,
        },
        {
          at: "2099-12-12T17:10:00-05:00",
          remaining: 2,
          bookable: true,
          closesAt: null,
        },
      ],
    },
  ];
  response = data;
  await renderTab();
  const days = screen.getByRole("radiogroup", { name: "Pickup day" });
  const [thu, sat] = within(days).getAllByRole<HTMLButtonElement>("radio");
  expect(thu.disabled).toBe(true);
  expect(thu.textContent).toContain("Closed");
  expect(sat.getAttribute("aria-checked")).toBe("true");
  expect(screen.getByTestId("slot-2099-12-12T17:00:00-05:00")).toBeTruthy();
});

// The kitchen closes a time, or fills it with walk-ins (remaining 0): the
// order already there keeps its own places when it's edited, and no more.
test("an order at a time the kitchen closed keeps its own places", () => {
  const data = pizzaJson();
  data.pickupDays[0].slots[1].remaining = 0;
  const slots = freeUp(data, bookedOrder("card")).pickupDays[0].slots;
  expect(slots.map((s) => s.remaining).slice(0, 2)).toEqual([0, 1]);
});

// "toppings resize when you select them": a chip keeps the same border width
// and padding picked or not (the selected ring is an inset shadow).
test("chips keep their box when picked: same border width and padding", async () => {
  const user = userEvent.setup();
  await renderTab();
  const box = (el: HTMLElement) => {
    const s = getComputedStyle(el);
    return [
      s.borderTopWidth,
      s.borderRightWidth,
      s.borderBottomWidth,
      s.borderLeftWidth,
      s.paddingTop,
      s.paddingRight,
      s.paddingBottom,
      s.paddingLeft,
      s.fontWeight,
    ];
  };

  // time chips
  const before = box(slot("20"));
  expect(before[0]).toBe("1.5px");
  await user.click(slot("20"));
  expect(slot("20").getAttribute("aria-checked")).toBe("true");
  expect(box(slot("20"))).toEqual(before);
  expect(box(slot("10"))).toEqual(before);

  // topping chips
  await user.click(more("Plain Red"));
  const [pie] = within(screen.getByTestId("pizza-100")).getAllByTestId(
    "pie-toppings"
  );
  const offBox = box(chip(pie, /Extra basil/));
  await user.click(chip(pie, /Extra basil/));
  expect(chip(pie, /Extra basil/).getAttribute("aria-pressed")).toBe("true");
  expect(box(chip(pie, /Extra basil/))).toEqual(offBox);
  expect(offBox).toEqual(before);
});

// Plain Red + Pepperoni at 6:10, the time's last spot and the night's last
// pepperoni until this order gives them back
const bookedOrder = (
  paidWith: "credits" | "card"
): PreorderResponse["myOrders"][number] => ({
  id: 5,
  pickupSlotAt: "2099-12-10T18:10:00.000-05:00",
  comments: "extra crispy",
  stripeChargeAmount: paidWith === "card" ? 33 : null,
  pickupDayId: 40,
  paidWith,
  credits: paidWith === "credits" ? 5 : 0,
  editable: true,
  editableUntil: null,
  cancellable: paidWith === "credits",
  items: [
    {
      name: "Plain Red + Pepperoni",
      itemId: 100,
      quantity: 1,
      price: 33,
      modifierIds: [1],
    },
  ],
});

test("Edit fills in the form, counts the order's own room, and saves with PUT", async () => {
  response = { ...pizzaJson(), member, myOrders: [bookedOrder("credits")] };
  putResult = () =>
    Promise.resolve({ data: { ...response, placedOrder: placed("credits") } });
  const user = userEvent.setup();
  await renderTab();

  await user.click(screen.getByRole("button", { name: "Edit" }));
  expect(screen.getByTestId("pizza-editing")).toBeTruthy();
  expect(screen.queryByTestId("pizza-booked")).toBeNull();
  expect(slot("10").getAttribute("aria-checked")).toBe("true");
  // 6:10 had 1 spot left; with this order's pie back it fits 2
  expect(screen.getByTestId("pizza-room").textContent).toContain("up to 2");
  const plain = screen.getByTestId("pizza-100");
  expect(within(plain).getByRole("status").textContent).toBe("1");
  expect(chip(plain, /Pepperoni/).getAttribute("aria-pressed")).toBe("true");
  expect(chip(plain, /Pepperoni/).disabled).toBe(false);
  expect(screen.getByDisplayValue("extra crispy")).toBeTruthy();
  expect(screen.queryByRole("radiogroup", { name: "Pay with" })).toBeNull();
  // nothing priced has changed yet: plain "Save changes", not "(no change)",
  // which read as if a new time weren't a change
  expect(screen.getByRole("button", { name: "Save changes" })).toBeTruthy();

  await user.click(more("Sweet & Spicy"));
  const save = screen.getByRole("button", { name: "Save changes (4 more)" });
  await act(async () => {
    await user.click(save);
  });
  await waitFor(() => expect(putMock).toHaveBeenCalledTimes(1));
  const [url, body] = putMock.mock.calls[0];
  expect(url).toBe("/orders/5.json");
  expect(body).toMatchObject({
    pickupSlotAt: "2099-12-10T18:10:00-05:00",
    comments: "extra crispy",
    cart: [
      { itemId: 100, quantity: 1, pickupDayId: 40, modifierIds: [1] },
      { itemId: 101, quantity: 1, pickupDayId: 40, modifierIds: [] },
    ],
  });
  expect(postMock).not.toHaveBeenCalled();

  const notice = await screen.findByTestId("pizza-booked-notice");
  expect(notice.textContent).toContain("Saved your changes");
  expect(screen.queryByTestId("pizza-confirmation")).toBeNull();
  expect(onRefresh).toHaveBeenCalledTimes(1);
});

test("with credits for pizza switched off, a credit order still edits in credits", async () => {
  const noCredits = { ...member, canPayWithCredits: false };
  response = {
    ...pizzaJson(),
    member: noCredits,
    myOrders: [bookedOrder("credits")],
  };
  putResult = () =>
    Promise.resolve({ data: { ...response, placedOrder: placed("credits") } });
  const user = userEvent.setup();
  await renderTab();

  await user.click(screen.getByRole("button", { name: "Edit" }));
  expect(
    screen.getByText(
      "Paid with credits. Changes take or give back the difference."
    )
  ).toBeTruthy();
  await user.click(more("Sweet & Spicy"));
  await act(async () => {
    await user.click(
      screen.getByRole("button", { name: "Save changes (4 more)" })
    );
  });
  await waitFor(() => expect(putMock).toHaveBeenCalledTimes(1));
  expect(putMock.mock.calls[0][0]).toBe("/orders/5.json");
});

test("Keep my order as is leaves the form", async () => {
  response = { ...pizzaJson(), member, myOrders: [bookedOrder("credits")] };
  const user = userEvent.setup();
  await renderTab();
  await user.click(screen.getByRole("button", { name: "Edit" }));
  await user.click(screen.getByRole("button", { name: "Keep my order as is" }));
  expect(screen.queryByTestId("pizza-editing")).toBeNull();
  expect(screen.getByTestId("pizza-booked")).toBeTruthy();
  expect(putMock).not.toHaveBeenCalled();
});

test("Cancel order asks first, then gives the credits back", async () => {
  response = { ...pizzaJson(), member, myOrders: [bookedOrder("credits")] };
  putResult = () =>
    Promise.resolve({
      data: { ...response, myOrders: [], cancelledOrderId: 5 },
    });
  const user = userEvent.setup();
  await renderTab();

  await user.click(screen.getByRole("button", { name: "Cancel order" }));
  expect(putMock).not.toHaveBeenCalled();
  const confirm = screen.getByTestId("pizza-cancel-confirm");
  expect(confirm.textContent).toContain(
    "Cancel this order? Your 5 credits come back."
  );
  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Yes, cancel it" }));
  });
  await waitFor(() => expect(putMock).toHaveBeenCalledTimes(1));
  expect(putMock.mock.calls[0]).toEqual(["/orders/5.json", { cart: [] }]);
  expect(onData).toHaveBeenCalledTimes(1);
  expect(onRefresh).toHaveBeenCalledTimes(1);
  expect(
    (await screen.findByTestId("pizza-booked-notice")).textContent
  ).toContain("Order cancelled. Your 5 credits are back.");
});

test("a refused cancel shows the server's reason inline", async () => {
  response = { ...pizzaJson(), member, myOrders: [bookedOrder("credits")] };
  putResult = () =>
    Promise.reject({
      response: { status: 422, data: { message: "Ordering has closed" } },
    });
  const user = userEvent.setup();
  await renderTab();
  await user.click(screen.getByRole("button", { name: "Cancel order" }));
  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Yes, cancel it" }));
  });
  expect((await screen.findByRole("alert")).textContent).toBe(
    "Ordering has closed"
  );
});

test("a card order: edit only up to what was paid, and email to cancel", async () => {
  response = { ...pizzaJson(), member, myOrders: [bookedOrder("card")] };
  const user = userEvent.setup();
  await renderTab();

  expect(screen.queryByRole("button", { name: "Cancel order" })).toBeNull();
  expect(screen.getByTestId("pizza-card-cancel-note").textContent).toBe(
    "To cancel a card order, email us at orders@example.com."
  );

  await user.click(screen.getByRole("button", { name: "Edit" }));
  expect(screen.getByTestId("pizza-card-edit-note").textContent).toContain(
    "Card orders can be changed as long as the total doesn't go up."
  );
  // pepperoni off: $30, under the $33 paid
  await user.click(chip(screen.getByTestId("pizza-100"), /Pepperoni/));
  expect(
    screen.getByRole<HTMLButtonElement>("button", { name: "Save changes" })
      .disabled
  ).toBe(false);

  await user.click(more("Sweet & Spicy"));
  expect(screen.getByTestId("pizza-over-paid").textContent).toBe(
    "This would cost more than you paid. Email us at orders@example.com to add to a card order."
  );
  expect(
    screen.getByRole<HTMLButtonElement>("button", {
      name: "Costs more than you paid",
    }).disabled
  ).toBe(true);
});

test("a card order whose pizza went up in price can still change its time", async () => {
  const risen = pizzaJson();
  risen.items = risen.items.map((i) =>
    i.id === 100 ? { ...i, price: 35 } : i
  );
  response = { ...risen, member, myOrders: [bookedOrder("card")] };
  const user = userEvent.setup();
  await renderTab();

  await user.click(screen.getByRole("button", { name: "Edit" }));
  await user.click(slot("20"));
  // Plain Red + Pepperoni is $38 today, but this order paid $33 for it
  expect(screen.queryByTestId("pizza-over-paid")).toBeNull();
  expect(
    within(screen.getByTestId("pizza-bar")).getByText("$33.00")
  ).toBeTruthy();
  expect(
    screen.getByRole<HTMLButtonElement>("button", { name: "Save changes" })
      .disabled
  ).toBe(false);

  // a new pie on top of it is still more than was paid
  await user.click(more("Sweet & Spicy"));
  expect(screen.getByTestId("pizza-over-paid")).toBeTruthy();
  expect(
    screen.getByRole<HTMLButtonElement>("button", {
      name: "Costs more than you paid",
    }).disabled
  ).toBe(true);
});

// The client side of the 86 rule (Codex review on #501): what the order holds
// may stay, nothing more goes on
test("editing: an 86'd topping stays on the pies that had it, no more", async () => {
  const data = pizzaJson();
  data.modifiers = data.modifiers.map((m) =>
    m.id === 1 ? { ...m, available: false } : m
  );
  response = { ...data, member, myOrders: [bookedOrder("credits")] };
  const user = userEvent.setup();
  await renderTab();
  await user.click(screen.getByRole("button", { name: "Edit" }));

  const [first] = screen.getAllByTestId("pie-toppings");
  const kept = chip(first, /Pepperoni/);
  expect(kept.getAttribute("aria-pressed")).toBe("true");
  expect(kept.textContent).toContain("Out tonight · 1 on your order");

  await user.click(more("Plain Red"));
  const second = screen.getAllByTestId("pie-toppings")[1];
  expect(chip(second, /Pepperoni/).disabled).toBe(true);

  // moving it to the other pie is fine
  await user.click(chip(first, /Pepperoni/));
  expect(chip(second, /Pepperoni/).disabled).toBe(false);
});

test("editing: a pizza switched off keeps the order's pies, no more", async () => {
  const data = pizzaJson();
  data.items = data.items.map((i) =>
    i.id === 100 ? { ...i, available: false } : i
  );
  response = { ...data, member, myOrders: [bookedOrder("credits")] };
  const user = userEvent.setup();
  await renderTab();
  await user.click(screen.getByRole("button", { name: "Edit" }));

  const plain = screen.getByTestId("pizza-100");
  expect(within(plain).getByRole("status").textContent).toBe("1");
  expect(within(plain).getByTestId("pizza-out-tonight").textContent).toBe(
    "Out tonight. You can keep the 1 on your order."
  );
  expect(more("Plain Red").disabled).toBe(true);
  expect(more("Plain Red").title).toBe("Out tonight");
  // another pizza still fits the time
  expect(more("Sweet & Spicy").disabled).toBe(false);

  // taken off, it can go back on: the order still holds it
  await user.click(screen.getByRole("button", { name: "One less Plain Red" }));
  expect(more("Plain Red").disabled).toBe(false);
  await user.click(more("Plain Red"));
  expect(more("Plain Red").disabled).toBe(true);
});

// Ordering during service: the night is past its deadline but the chef left
// the switch on, so times at least the cutoff away can still be booked.
const inService = (): PreorderResponse => {
  const data = pizzaJson({
    inService: true,
    serviceNote:
      "Orders placed during pickup hours may need an extra 5-10 minutes. Thanks!",
  });
  const [day] = data.pickupDays;
  data.pickupDays = [
    {
      ...day,
      inService: true,
      slots: [
        // started: never bookable
        {
          ...day.slots[0],
          remaining: 2,
          bookable: false,
          closesAt: "2000-01-01T00:00:00-05:00",
        },
        // inside the cutoff
        {
          ...day.slots[1],
          bookable: false,
          closesAt: "2000-01-01T00:00:00-05:00",
        },
        {
          ...day.slots[2],
          bookable: true,
          closesAt: "2099-12-10T18:15:00-05:00",
        },
      ],
    },
  ];
  return data;
};

test("during service: the chef's note, no closed box, and only times still open", async () => {
  response = inService();
  await renderTab();
  expect(screen.getByTestId("pizza-service-note").textContent).toContain(
    "may need an extra 5-10 minutes"
  );
  expect(screen.queryByText("Ordering is closed for this menu")).toBeNull();
  expect(screen.getByTestId("pizza-band").textContent).toContain(
    "still taking orders"
  );
  expect(screen.getByText(/Pick a time at least 5 minutes away/)).toBeTruthy();
  expect(screen.queryByTestId("slot-2099-12-10T18:00:00-05:00")).toBeNull();
  expect(screen.queryByTestId("slot-2099-12-10T18:10:00-05:00")).toBeNull();
  expect(slot("20")).toBeTruthy();
});

test("during service: a time whose cutoff passed since the page loaded goes away", async () => {
  const data = inService();
  data.pickupDays[0].slots[2].closesAt = "2000-01-01T00:00:00-05:00";
  response = data;
  await renderTab();
  expect(screen.queryByTestId("slot-2099-12-10T18:20:00-05:00")).toBeNull();
  expect(screen.getByTestId("pizza-service-no-times")).toBeTruthy();
});

test("before the deadline nothing changes: no note, the usual Order by", async () => {
  await renderTab();
  expect(screen.queryByTestId("pizza-service-note")).toBeNull();
  expect(screen.getByText(/Order by/)).toBeTruthy();
  expect(slot("00")).toBeTruthy();
});

test("an order placed during service counts down, then locks", async () => {
  const until = new Date(Date.now() + 90_000).toISOString();
  const order = { ...bookedOrder("credits"), editableUntil: until };
  response = { ...inService(), member, myOrders: [order] };
  await renderTab();
  const grace = screen.getByTestId("pizza-grace-5");
  expect(grace.textContent).toMatch(
    /You can change this order until .+ \(1:(29|30) left\)/
  );
  expect(screen.getByRole("button", { name: "Edit" })).toBeTruthy();
  expect(screen.getByRole("button", { name: "Cancel order" })).toBeTruthy();

  cleanup();
  const past = {
    ...order,
    editableUntil: new Date(Date.now() - 1000).toISOString(),
  };
  response = { ...inService(), member, myOrders: [past] };
  await renderTab();
  expect(screen.getByTestId("pizza-locked-5").textContent).toContain(
    "Locked in"
  );
  expect(screen.queryByRole("button", { name: "Edit" })).toBeNull();
  expect(screen.queryByRole("button", { name: "Cancel order" })).toBeNull();
});

test("the confirmation of an order placed during service offers a change until its grace ends", async () => {
  const until = new Date(Date.now() + 120_000).toISOString();
  response = { ...inService(), member };
  const order = { ...bookedOrder("credits"), id: 77, editableUntil: until };
  postResult = () =>
    Promise.resolve({
      data: {
        ...response,
        myOrders: [order],
        placedOrder: { ...placed("credits"), editableUntil: until },
      },
    });
  const user = userEvent.setup();
  const { rerender } = await renderTab();
  await user.click(slot("20"));
  await user.click(more("Sweet & Spicy"));
  await user.click(screen.getByRole("button", { name: "Place order" }));
  await waitFor(() => expect(onData).toHaveBeenCalled());
  // the tab gets the server's answer back as its data
  const { default: PizzaTab } = await import("menu/PizzaTab");
  rerender(
    <SettingsContext.Provider value={{ onRefresh }}>
      <PizzaTab data={onData.mock.calls[0][0]} onData={onData} />
    </SettingsContext.Provider>
  );
  expect(screen.getByTestId("pizza-confirmation-grace").textContent).toMatch(
    /You can until .+ \((1:59|2:00) left\)/
  );
  await user.click(screen.getByRole("button", { name: "Change my order" }));
  expect(screen.getByTestId("pizza-editing").textContent).toContain("(by ");
});
