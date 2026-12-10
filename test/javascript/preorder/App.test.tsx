import { afterEach, beforeEach, expect, mock, test } from "bun:test";
import { act, cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import React from "react";

import type { PreorderResponse } from "../../../app/javascript/types/api";
import { parse, shortTime } from "../../../app/javascript/lib/dates";

// Pizza night, Thursday 12/10: 6:00–6:30 in 10-minute slots of 2 (#449)
function preorderJson(
  overrides: Partial<PreorderResponse["menu"] & object> = {}
): PreorderResponse {
  return {
    menu: {
      id: 9,
      name: "Pizza Mazone",
      menuNote: "Ezra's pizza night!",
      opensAt: "2020-12-08T12:00:00-05:00",
      maxPerOrder: 2,
      isCurrent: true,
      notOpenYet: false,
      orderingClosed: false,
      orderingStatus: "open",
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
        slots: [
          { at: "2099-12-10T18:00:00-05:00", remaining: 0 },
          { at: "2099-12-10T18:10:00-05:00", remaining: 1 },
          { at: "2099-12-10T18:20:00-05:00", remaining: 2 },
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
        modifierIds: [1, 2],
        pickupDays: [{ id: 40, remaining: null }],
      },
      {
        id: 101,
        name: "Sweet & Spicy",
        description: "Hot honey",
        price: 30,
        credits: 4,
        creditValue: 7.5,
        vegan: false,
        available: true,
        image: null,
        modifierIds: [2],
        pickupDays: [{ id: 40, remaining: null }],
      },
    ],
    myOrders: [],
    member: null,
    placedOrder: null,
  };
}

let response = preorderJson();
const getMock = mock(() => Promise.resolve({ data: response }));
const postMock = mock((_url: string, _body: unknown) =>
  Promise.resolve({
    data: {
      ...response,
      placedOrder: {
        id: 77,
        pickupSlotAt: "2099-12-10T18:20:00-05:00",
        comments: "light on the sauce",
        stripeReceiptUrl: null,
        stripeChargeAmount: 63,
        email: "pizza@example.com",
        items: [
          { name: "Plain Red + Pepperoni", quantity: 1, price: 33 },
          { name: "Sweet & Spicy", quantity: 1, price: 30 },
        ],
      },
    },
  })
);

mock.module("axios", () => ({
  default: Object.assign(mock(), { get: getMock, post: postMock }),
}));

async function renderApp() {
  const { default: App } = await import("preorder/App");
  const result = render(<App />);
  await screen.findByText("Pizza Mazone");
  return result;
}

beforeEach(() => {
  response = preorderJson();
  getMock.mockClear();
  postMock.mockClear();
});
afterEach(cleanup);

test("full slots are off, and a slot must fit the whole order", async () => {
  const user = userEvent.setup();
  await renderApp();

  const slot = (time: string) =>
    screen.getByTestId(
      `slot-2099-12-10T18:${time}:00-05:00`
    ) as HTMLButtonElement;
  expect(slot("00").disabled).toBe(true);
  expect(slot("00").textContent).toContain("Full");
  expect(slot("10").disabled).toBe(false);

  const plain = screen.getByTestId("pizza-100");
  const spicy = screen.getByTestId("pizza-101");
  await user.click(plain.querySelector("button")!);
  await user.click(spicy.querySelector("button")!);

  // two pizzas don't fit the slot with one left
  expect(slot("10").disabled).toBe(true);
  expect(slot("20").disabled).toBe(false);
});

test("two pizzas max, toppings per pizza and their stock", async () => {
  const user = userEvent.setup();
  await renderApp();

  const plain = screen.getByTestId("pizza-100");
  const spicy = screen.getByTestId("pizza-101");
  expect(spicy.textContent).not.toContain("Pepperoni");
  expect(plain.textContent).toContain("1 left!");

  await user.click(screen.getByRole("checkbox", { name: /Pepperoni/ }));
  await user.click(plain.querySelector("button")!);
  const pepperoni = screen.getByRole("checkbox", {
    name: /Pepperoni/,
  }) as HTMLInputElement;
  expect(pepperoni.disabled).toBe(true);
  expect(plain.textContent).toContain("sold out");

  await user.click(spicy.querySelector("button")!);
  expect(screen.getByTestId("preorder-cart").textContent).toContain(
    "Plain Red + Pepperoni$33.00"
  );
  expect(screen.getByTestId("max-per-order")).toBeTruthy();
  expect((spicy.querySelector("button") as HTMLButtonElement).disabled).toBe(
    true
  );
  expect(screen.getByText("$63.00")).toBeTruthy();
});

test("places the order with its slot, toppings and note", async () => {
  const user = userEvent.setup();
  await renderApp();

  await user.click(screen.getByRole("checkbox", { name: /Pepperoni/ }));
  await user.click(screen.getByTestId("pizza-100").querySelector("button")!);
  await user.click(screen.getByTestId("pizza-101").querySelector("button")!);
  await user.click(screen.getByTestId("slot-2099-12-10T18:20:00-05:00"));
  await user.type(screen.getByLabelText("Note"), "light on the sauce");
  await user.type(screen.getByLabelText("First Name"), "Pizza");
  await user.type(screen.getByLabelText("Last Name"), "Fan");
  await user.type(screen.getByLabelText("Email"), "pizza@example.com");
  await user.type(screen.getByLabelText("Phone"), "410-555-0100");
  await user.type(screen.getByTestId("payment-element"), "4242");

  const pay = screen.getByRole<HTMLButtonElement>("button", {
    name: "Charge credit card $63.00",
  });
  await waitFor(() => expect(pay.disabled).toBe(false));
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
    phone: "410-555-0100",
    confirmationTokenId: "ctoken_test",
    cart: [
      { itemId: 100, quantity: 1, pickupDayId: 40, modifierIds: [1] },
      { itemId: 101, quantity: 1, pickupDayId: 40, modifierIds: [] },
    ],
  });

  const confirmation = await screen.findByTestId("preorder-confirmation");
  expect(confirmation.textContent).toContain("We've got your order!");
  expect(confirmation.textContent).toContain(
    `at ${shortTime(parse("2099-12-10T18:20:00-05:00"))}`
  );
  expect(confirmation.textContent).toContain("Plain Red + Pepperoni");
  await user.click(screen.getByRole("button", { name: "Place another order" }));
  expect(screen.getByTestId("pizza-100")).toBeTruthy();
});

test("before opens_at it says when pre-orders open", async () => {
  response = preorderJson({ notOpenYet: true });
  await renderApp();
  expect(screen.getByTestId("preorder-status").textContent).toContain(
    "Pre-orders open Tue, Dec 8 at"
  );
  expect(
    (
      screen
        .getByTestId("pizza-100")
        .querySelector("button") as HTMLButtonElement
    ).disabled
  ).toBe(true);
});

test("sold out when every slot is full", async () => {
  response = preorderJson();
  response.pickupDays[0].slots = response.pickupDays[0].slots.map((s) => ({
    ...s,
    remaining: 0,
  }));
  await renderApp();
  expect(screen.getByTestId("preorder-status").textContent).toContain(
    "sold out"
  );
});

test("no pre-order menu", async () => {
  response = { ...preorderJson(), menu: null };
  const { default: App } = await import("preorder/App");
  render(<App />);
  expect((await screen.findByTestId("no-preorder")).textContent).toContain(
    "Nothing to pre-order right now"
  );
});
