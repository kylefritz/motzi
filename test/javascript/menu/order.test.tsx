import React from "react";
import { expect, test } from "bun:test";
import { render, screen } from "@testing-library/react";

import { DateTime } from "luxon";

import Order from "menu/Order";
import mockMenuJson from "./mockMenuJson";

test("Order snapshot", () => {
  const { order, ...data } = mockMenuJson();
  if (!order) {
    throw new Error("mockMenuJson returned no order");
  }
  render(<Order {...data} order={order} />);

  expect(screen.getByText("We've got your order!")).toBeTruthy();
  expect(screen.getByText("Classic")).toBeTruthy();
});

// A placed order files Pay It Forward under a pickup day. That day showed as
// an empty heading ("Thursday 12/17") over nothing, which a member read as a
// pickup they hadn't asked for (holiday order, 2026-12-11).
test("Pay It Forward doesn't add an empty pickup-day heading", () => {
  const { order, menu, ...data } = mockMenuJson();
  if (!order) {
    throw new Error("mockMenuJson returned no order");
  }
  const [first] = menu.pickupDays;
  const second = {
    id: 2,
    pickupAt: DateTime.fromISO(first.pickupAt).plus({ days: 2 }).toISO()!,
    orderDeadlineAt: first.orderDeadlineAt,
  };
  const twoDayMenu = { ...menu, pickupDays: [first, second] };
  const withPayItForward = {
    ...order,
    items: [
      ...order.items,
      {
        itemId: -1,
        quantity: 1,
        pickupDayId: second.id,
        pickupAt: second.pickupAt,
        day: DateTime.fromISO(second.pickupAt).toFormat("cccc"),
        paidWithCredits: false,
      },
    ],
  };
  render(<Order {...data} menu={twoDayMenu} order={withPayItForward} />);

  const headings = screen
    .getAllByRole("heading", { level: 6 })
    .map((h) => h.textContent);
  expect(headings).toContain(DateTime.fromISO(first.pickupAt).toFormat("cccc"));
  expect(headings).toContain("Pay It Forward");
  expect(headings).not.toContain(
    DateTime.fromISO(second.pickupAt).toFormat("cccc")
  );
});
