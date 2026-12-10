import { expect, test } from "bun:test";
import {
  dayAndTime,
  dayLabels,
  toPayload,
  validateDay,
  valuesForNewDay,
  valuesFromDay,
} from "builder/lib/shopTime";
import {
  hasLimit,
  itemSummary,
  limitStamps,
  reorderChanges,
  sortMenuItems,
  stockStamps,
} from "builder/lib/summary";
import type {
  AdminMenuItem,
  AdminPickupDay,
} from "../../../app/javascript/types/api";

// The server sends shop (Eastern) times with their offset and reads the
// zone-less times the builder sends back as Eastern. The form must show and
// send the shop's wall clock whatever zone the browser (or this test run) is in.
test("a pickup day round-trips in the shop's wall-clock time", () => {
  // a winter day (EST, -05:00) and a summer day (EDT, -04:00)
  for (const [pickupAt, orderDeadlineAt, date, closeDate] of [
    ["2026-12-17T12:00:00.000-05:00", "2026-12-16T21:00:00.000-05:00", "2026-12-17", "2026-12-16"], // prettier-ignore
    ["2026-07-16T12:00:00.000-04:00", "2026-07-15T21:00:00.000-04:00", "2026-07-16", "2026-07-15"], // prettier-ignore
  ]) {
    const values = valuesFromDay({ pickupAt, orderDeadlineAt });
    expect(values).toEqual({
      date,
      pickupTime: "12:00",
      closeTime: "21:00",
      closeOn: "1",
      closeDate,
    });
    expect(toPayload(values)).toEqual({
      pickupAt: `${date}T12:00`,
      orderDeadlineAt: `${closeDate}T21:00`,
    });
    expect(dayAndTime(pickupAt)).toMatch(/^Thu, \w+ \d+ at 12p$/);
  }
});

test("a late-evening pickup stays on its own day", () => {
  // 11pm Eastern is already the next day in UTC
  const values = valuesFromDay({
    pickupAt: "2026-12-17T23:00:00.000-05:00",
    orderDeadlineAt: "2026-12-17T21:00:00.000-05:00",
  });
  expect(values.date).toBe("2026-12-17");
  expect(values.closeOn).toBe("0");
});

test('"N days before" counts calendar days across a clock change', () => {
  // US clocks go forward on Sunday 2026-03-08: Monday's "day before" is the
  // 23-hour Sunday, and it's still one day before.
  const values = valuesFromDay({
    pickupAt: "2026-03-09T12:00:00.000-04:00",
    orderDeadlineAt: "2026-03-08T21:00:00.000-04:00",
  });
  expect(values.closeOn).toBe("1");
  expect(
    toPayload({ ...values, date: "2026-03-08", closeOn: "2" }).orderDeadlineAt
  ).toBe("2026-03-06T21:00");
});

test("a new day follows the last one by two days, or starts from the lead time", () => {
  const days = [
    { pickupAt: "2026-12-19T09:00:00.000-05:00", orderDeadlineAt: "2026-12-18T21:00:00.000-05:00" }, // prettier-ignore
    { pickupAt: "2026-12-17T12:00:00.000-05:00", orderDeadlineAt: "2026-12-16T21:00:00.000-05:00" }, // prettier-ignore
  ];
  expect(
    valuesForNewDay({ pickupDays: days, leadtimeHours: 27, defaultPickupDate: "2026-12-17" }) // prettier-ignore
  ).toEqual({
    date: "2026-12-21",
    pickupTime: "09:00",
    closeTime: "21:00",
    closeOn: "1",
    closeDate: "2026-12-20",
  });

  // no days yet: the week's Thursday at noon, closing 27 hours before
  expect(
    valuesForNewDay({ pickupDays: [], leadtimeHours: 27, defaultPickupDate: "2026-12-17" }) // prettier-ignore
  ).toEqual({
    date: "2026-12-17",
    pickupTime: "12:00",
    closeTime: "09:00",
    closeOn: "1",
    closeDate: "2026-12-16",
  });
  expect(
    valuesForNewDay({ pickupDays: [], leadtimeHours: 3, defaultPickupDate: "2026-12-17" }).closeOn // prettier-ignore
  ).toBe("0");
});

test("the day form needs a date, both times, and a deadline before pickup", () => {
  const good = { date: "2026-12-17", pickupTime: "12:00", closeTime: "21:00", closeOn: "1" as const, closeDate: "" }; // prettier-ignore
  expect(validateDay(good)).toEqual({});
  expect(validateDay({ ...good, date: "" })).toEqual({ date: "Pick a date." });
  expect(validateDay({ ...good, pickupTime: "" }).pickupTime).toBeTruthy();
  expect(validateDay({ ...good, closeOn: "date" }).closeDate).toBeTruthy();
  expect(validateDay({ ...good, closeOn: "0" })).toEqual({
    closeTime: "Orders need to close before pickup.",
  });
  expect(validateDay({ ...good, closeOn: "0", closeTime: "09:30" })).toEqual(
    {}
  );
});

test("two pickup days on the same weekday are told apart by date", () => {
  const labels = dayLabels([
    { id: 1, pickupAt: "2026-12-17T12:00:00.000-05:00" },
    { id: 2, pickupAt: "2026-12-19T09:00:00.000-05:00" },
    { id: 3, pickupAt: "2026-12-24T12:00:00.000-05:00" },
  ]);
  expect([...labels.values()]).toEqual(["Thu 12/17", "Sat", "Thu 12/24"]);
});

function item(menuItemId: number, sortOrder: number | null): AdminMenuItem {
  return { menuItemId, sortOrder } as AdminMenuItem;
}

test("items sort like the server: sort order, blanks last, then id", () => {
  const sorted = sortMenuItems([item(4, null), item(3, 2), item(2, null), item(1, 2)]); // prettier-ignore
  expect(sorted.map((i) => i.menuItemId)).toEqual([1, 3, 2, 4]);
});

test("moving an item swaps two numbers, or numbers a menu that isn't numbered", () => {
  // numbered (from 0, as copied menus used to be): two saves
  const numbered = [item(1, 0), item(2, 1), item(3, 2)];
  expect(reorderChanges(numbered, 2, -1)).toEqual([
    { menuItemId: 3, sortOrder: 1 },
    { menuItemId: 2, sortOrder: 2 },
  ]);
  // off either end: nothing
  expect(reorderChanges(numbered, 0, -1)).toEqual([]);
  expect(reorderChanges(numbered, 2, 1)).toEqual([]);

  // blanks or repeats: everything gets its place, 1..n, in the new order
  const blank = [item(1, null), item(2, null), item(3, null)];
  expect(reorderChanges(blank, 0, 1)).toEqual([
    { menuItemId: 2, sortOrder: 1 },
    { menuItemId: 1, sortOrder: 2 },
    { menuItemId: 3, sortOrder: 3 },
  ]);
  const repeated = [item(1, 1), item(2, 1), item(3, 3)];
  expect(reorderChanges(repeated, 1, -1)).toEqual([
    { menuItemId: 1, sortOrder: 2 },
  ]);
});

const THU_FRI_SAT = [
  { id: 1, pickupAt: "2026-12-10T12:00:00.000-05:00" },
  { id: 2, pickupAt: "2026-12-11T12:00:00.000-05:00" },
  { id: 3, pickupAt: "2026-12-12T09:00:00.000-05:00" },
] as AdminPickupDay[];

// an item on the given days, each with its limit (null: none)
function offered(
  limits: Record<number, number | null>,
  more: Partial<AdminMenuItem> = {}
): AdminMenuItem {
  return {
    subscriber: true,
    marketplace: true,
    payWhatYouCan: true,
    limitType: "day",
    weeklyLimit: null,
    pickupDays: Object.entries(limits).map(([pickupDayId, limit]) => ({
      id: 500 + Number(pickupDayId),
      pickupDayId: Number(pickupDayId),
      limit,
    })),
    ...more,
  } as AdminMenuItem;
}

test("most items have no limit, and so no stamp", () => {
  const plain = offered({ 1: null, 2: null, 3: null });
  expect(hasLimit(plain)).toBeFalse();
  expect(limitStamps(plain, THU_FRI_SAT)).toEqual([]);
  expect(itemSummary(plain, THU_FRI_SAT)).toBe("Thu, Fri, Sat · Everyone");
});

test("a limit is stamped in the fewest words that say it", () => {
  const stamps = (item: AdminMenuItem) => limitStamps(item, THU_FRI_SAT);
  // on one day only: the day is already plain from the row
  expect(stamps(offered({ 3: 12 }))).toEqual(["Limit 12"]);
  // the same on every day it's on
  expect(stamps(offered({ 1: 12, 3: 12 }))).toEqual(["Limit 12 a day"]);
  // different, or only some days: each day that has one
  expect(stamps(offered({ 1: 6, 2: null, 3: 12 }))).toEqual([
    "Thu limit 6",
    "Sat limit 12",
  ]);
  // 0 is sold out
  expect(stamps(offered({ 1: 0, 3: 0 }))).toEqual(["Sold out"]);
  expect(stamps(offered({ 1: 0, 3: null }))).toEqual(["Thu sold out"]);
  // per week: the per-day limits are kept but don't apply
  const weekly = offered({ 1: 5 }, { limitType: "week", weeklyLimit: 20 });
  expect(stamps(weekly)).toEqual(["Limit 20 a week"]);
  expect(hasLimit(offered({ 1: 5 }, { limitType: "week" }))).toBeFalse();

  expect(
    itemSummary(
      offered({ 3: 12 }, { subscriber: false, payWhatYouCan: false }),
      THU_FRI_SAT
    )
  ).toBe("Sat only · Marketplace only · fixed price · Limit 12");
});

test("an item's stock is stamped with what's on hand", () => {
  const cup = offered({ 1: null }, { stock: 6, stockLeft: 2 });
  expect(stockStamps(cup)).toEqual(["2 on hand"]);
  expect(stockStamps({ ...cup, stockLeft: 0 })).toEqual(["Out of stock"]);
  expect(
    stockStamps(offered({ 1: null }, { stock: null, stockLeft: null }))
  ).toEqual([]);
});
