import { afterEach, beforeEach, expect, test } from "bun:test";
import { Settings } from "luxon";

import {
  dayLabel,
  isPast,
  parse,
  shortTime,
  weekday,
} from "../../../app/javascript/lib/dates";
import {
  slotTime,
  shortDay,
} from "../../../app/javascript/packs/menu/pizza/logic";
import { withNow } from "../support/clock";

// A member's phone set to California, three hours behind the bakery
const originalZone = Settings.defaultZone;
beforeEach(() => {
  Settings.defaultZone = "America/Los_Angeles";
});
afterEach(() => {
  Settings.defaultZone = originalZone;
});

test("pickup times read in the bakery's clock, not the phone's", () => {
  const pickup = "2026-12-17T15:00:00.000-05:00"; // Thu 3p in Baltimore
  expect(shortTime(parse(pickup))).toBe("3p");
  expect(slotTime(pickup)).toBe("3p");
});

test("the weekday doesn't flip near midnight in another zone", () => {
  // Thu 12:30a in Baltimore is still Wednesday evening in California
  const pickup = "2026-12-17T00:30:00.000-05:00";
  expect(weekday(pickup)).toBe("Thursday");
  expect(shortDay(pickup)).toBe("Thu");
  expect(dayLabel(pickup, { withDate: true })).toBe("Thu 12/17");
});

test("isPast still compares instants", () => {
  const deadline = "2026-12-16T21:00:00.000-05:00"; // 9p ET = 6p PT
  withNow("2026-12-16T18:59:00.000-08:00", () => {
    expect(isPast(deadline)).toBe(true); // 9:59p ET
  });
  withNow("2026-12-16T17:59:00.000-08:00", () => {
    expect(isPast(deadline)).toBe(false); // 8:59p ET
  });
});
