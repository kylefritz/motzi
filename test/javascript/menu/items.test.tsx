import React from "react";
import { expect, test } from "bun:test";
import { fireEvent, render } from "@testing-library/react";

import mockMenuJson from "./mockMenuJson";
import Items, { DayButton, Item, dayOptions } from "menu/Items";
import { DateTime, Duration } from "luxon";
import { now } from "../support/clock";

const basePickupAt = now().plus(Duration.fromISO("PT24H")).toISO()!;

const basePickupDay = (id: number, remaining: number = 10) => ({
  id,
  pickupAt: basePickupAt,
  orderDeadlineAt: basePickupAt,
  remaining,
});

const baseItem = (overrides = {}) => ({
  id: 1,
  name: "Test item",
  description: "",
  price: 1,
  credits: 1,
  image: null,
  subscriber: true,
  marketplace: true,
  payWhatYouCan: true,
  pickupDays: [basePickupDay(1)],
  ...overrides,
});

test("items", () => {
  const { menu } = mockMenuJson();
  const { items } = menu;

  const { container } = render(<Items items={items} />);
  expect(container.querySelectorAll(".col-6.mb-4")).toHaveLength(6);
});

test("day1day2", () => {
  type ItemOverrides = Partial<ReturnType<typeof baseItem>>;
  const renderItem = (props: ItemOverrides) =>
    render(<Item onChange={() => {}} {...baseItem(props)} />);
  const expectButtons = (props: ItemOverrides) =>
    expect(renderItem(props).container.querySelectorAll("button"));

  expectButtons({
    pickupDays: [basePickupDay(1), basePickupDay(2)],
  }).toHaveLength(2);
  expectButtons({ pickupDays: [basePickupDay(1)] }).toHaveLength(1);
  expectButtons({ pickupDays: [] }).toHaveLength(0);
});

test("remaining deadline", () => {
  const renderDay = ({
    remaining = 10,
    orderDeadlineAt = basePickupAt,
  }: {
    remaining?: number;
    orderDeadlineAt?: string;
  }) =>
    render(
      <DayButton
        itemId={1}
        id={1}
        pickupAt={basePickupAt}
        orderDeadlineAt={orderDeadlineAt}
        remaining={remaining}
        onSetDayId={() => {}}
      />
    );

  expect(renderDay({ remaining: 4 }).container.textContent).toMatch("4 left");
  expect(
    renderDay({ remaining: 4 }).container.querySelector("button")?.disabled
  ).toBe(false);
  expect(
    renderDay({ remaining: 0 }).container.querySelector("button")?.disabled
  ).toBe(true);

  const orderDeadlineAt = now().minus(Duration.fromISO("PT1H")).toISO()!;
  expect(
    renderDay({ orderDeadlineAt }).container.querySelector("button")?.disabled
  ).toBe(true);
});

test("filters the menu to one pickup day", async () => {
  const { fireEvent, screen, within } = await import("@testing-library/react");
  const at = (hours: number) =>
    now().plus(Duration.fromObject({ hours })).toISO()!;
  const thu = {
    id: 11,
    pickupAt: at(24),
    orderDeadlineAt: at(20),
    remaining: 10,
  };
  const sat = {
    id: 12,
    pickupAt: at(72),
    orderDeadlineAt: at(68),
    remaining: 10,
  };
  const items = [
    baseItem({ id: 1, name: "Rye", pickupDays: [thu, sat] }),
    baseItem({ id: 2, name: "Thursday only", pickupDays: [thu] }),
    baseItem({ id: 3, name: "Saturday only", pickupDays: [sat] }),
  ];
  const { container } = render(<Items items={items} onAddToCart={() => {}} />);
  const filter = within(screen.getByTestId("day-filter"));
  const names = () =>
    Array.from(container.querySelectorAll(".col-6.mb-4 img")).map((img) =>
      img.getAttribute("alt")
    );

  expect(names()).toEqual(["Rye", "Thursday only", "Saturday only"]);
  const buttons = filter.getAllByRole("button");
  expect(buttons.map((b) => b.textContent)).toHaveLength(3);
  expect(buttons[0].getAttribute("aria-pressed")).toBe("true");

  // pick the second day: only its items, each with just that day's button
  fireEvent.click(buttons[2]);
  expect(names()).toEqual(["Rye", "Saturday only"]);
  expect(screen.queryByTestId("pickup-day-1-11")).toBeNull();
  expect(screen.getByTestId("pickup-day-1-12")).toBeTruthy();

  fireEvent.click(filter.getByRole("button", { name: "All days" }));
  expect(names()).toHaveLength(3);
});

test("no day filter when everything picks up the same day", () => {
  const { container } = render(<Items items={[baseItem()]} />);
  expect(container.querySelector("[data-testid=day-filter]")).toBeNull();
});

test("a day whose ordering has closed is crossed out but still filters", async () => {
  const { fireEvent, screen, within } = await import("@testing-library/react");
  const at = (hours: number) =>
    now().plus(Duration.fromObject({ hours })).toISO()!;
  const thu = {
    id: 21,
    pickupAt: at(2),
    orderDeadlineAt: at(-10),
    remaining: 10,
  };
  const sat = {
    id: 22,
    pickupAt: at(72),
    orderDeadlineAt: at(68),
    remaining: 10,
  };
  const items = [
    baseItem({ id: 1, name: "Rye", pickupDays: [thu, sat] }),
    baseItem({ id: 2, name: "Saturday only", pickupDays: [sat] }),
  ];
  render(<Items items={items} onAddToCart={() => {}} />);
  const [, closedDay, openDay] = within(
    screen.getByTestId("day-filter")
  ).getAllByRole("button");

  expect(closedDay.style.textDecoration).toBe("line-through");
  expect(closedDay.getAttribute("aria-label")).toMatch(/ordering closed/);
  expect(openDay.style.textDecoration).toBe("");

  fireEvent.click(closedDay);
  expect(closedDay.getAttribute("aria-pressed")).toBe("true");
  expect(screen.queryByTestId("pickup-day-2-22")).toBeNull();

  // the item's own button for that day is the day crossed out, not "Closed"
  const rye = within(screen.getByTestId("item-1"));
  const closedButton = rye.getByRole("button", { name: /ordering closed/ });
  expect(closedButton.style.textDecoration).toBe("line-through");
  expect((closedButton as HTMLButtonElement).disabled).toBe(true);
  expect(closedButton.textContent).not.toMatch(/closed/i);
});

// A holiday menu: Thu, Fri, Sat and the next week's Wednesday. Every label
// gets its date so it's clear which Wednesday; a usual week stays "Thu".
test("a menu spanning two weeks labels each day with its date", async () => {
  const { screen, within } = await import("@testing-library/react");
  const thursday = DateTime.fromISO("2099-12-17T12:00").set({ weekday: 4 });
  const day = (id: number, days: number) => ({
    id,
    pickupAt: thursday.plus({ days }).toISO()!,
    orderDeadlineAt: thursday.plus({ days: days - 1 }).toISO()!,
    remaining: 10,
  });
  const [thu, fri, sat, wed] = [day(21, 0), day(22, 1), day(23, 2), day(24, 6)];
  const md = (d: { pickupAt: string }) =>
    DateTime.fromISO(d.pickupAt).toFormat("M/d");

  render(
    <Items
      items={[
        baseItem({ id: 7, name: "Babka", pickupDays: [fri, sat, wed, thu] }),
      ]}
      onAddToCart={() => {}}
    />
  );
  const filter = within(screen.getByTestId("day-filter"));
  expect(filter.getAllByRole("button").map((b) => b.textContent)).toEqual([
    "All days",
    `Thu ${md(thu)}`,
    `Fri ${md(fri)}`,
    `Sat ${md(sat)}`,
    `Wed ${md(wed)}`,
  ]);
  expect(screen.getByTestId("pickup-day-7-24").textContent).toContain(
    `Wed ${md(wed)}`
  );
});

test("dayOptions: one week keeps plain weekdays", () => {
  const thursday = DateTime.fromISO("2099-12-17T12:00").set({ weekday: 4 });
  const days = [0, 2].map((n, i) => ({
    id: i + 1,
    pickupAt: thursday.plus({ days: n }).toISO(),
    orderDeadlineAt: thursday.plus({ days: n - 1 }).toISO(),
    remaining: 10,
  }));
  expect(
    dayOptions([baseItem({ pickupDays: days })]).map((o) => o.label)
  ).toEqual(["Thu", "Sat"]);
});

test("an empty menu doesn't say 'Nothing for that day' when no day is chosen", () => {
  const { container } = render(<Items items={[]} />);
  expect(container.textContent).not.toContain("Nothing for that day");
});

// error_events #4183: a member had a day open (quantity picker showing) when
// the menu refreshed without that day, and /menu crashed with "Cannot
// destructure property 'remaining' from null or undefined value".
test("a chosen day that drops off the menu goes back to the day buttons instead of crashing", () => {
  const props = baseItem({
    pickupDays: [basePickupDay(1), basePickupDay(2)],
  });
  const { container, rerender } = render(
    <Item onChange={() => {}} {...props} />
  );

  const firstDay = container.querySelector("button") as HTMLButtonElement;
  fireEvent.click(firstDay);
  expect(container.textContent).toMatch(/Add/i);

  rerender(
    <Item onChange={() => {}} {...props} pickupDays={[basePickupDay(2)]} />
  );

  expect(container.querySelectorAll("button")).toHaveLength(1);
  expect(container.textContent).not.toMatch(/Add to cart/i);
});
