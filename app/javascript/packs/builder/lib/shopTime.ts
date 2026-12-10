// Pickup days in the bakery's own clock.
//
// The server sends every time with the shop's UTC offset
// ("2026-12-17T12:00:00.000-05:00") and reads the times the builder sends
// back ("2026-12-17T12:00", no zone) as shop time. So the builder never
// converts to the browser's zone: it shows and edits the wall-clock time in
// the string, and an operator on a laptop set to another zone still sees
// "Thu at 12p" and saves what they see.
import { DateTime } from "luxon";
import { shortDate, shortTime } from "../../../lib/dates";

export function shopTime(iso: string): DateTime {
  return DateTime.fromISO(iso, { setZone: true, locale: "en-US" });
}

/** "Thu" */
export function dayAbbr(iso: string): string {
  return shopTime(iso).toFormat("ccc");
}

/** "Wed, Jan 10 at 10a" */
export function dayAndTime(iso: string): string {
  const dt = shopTime(iso);
  return `${shortDate(dt)} at ${shortTime(dt)}`;
}

/** "Wed 1/10" */
export function dayAndDate(iso: string): string {
  return shopTime(iso).toFormat("ccc L/d");
}

/**
 * A label per pickup day for chips and summaries: "Thu", "Sat". When two days
 * fall on the same weekday (a holiday menu), the date is added: "Thu 12/17".
 */
export function dayLabels<T extends { id: number; pickupAt: string }>(
  days: T[]
): Map<number, string> {
  const abbrs = days.map((day) => dayAbbr(day.pickupAt));
  return new Map(
    days.map((day, index) => {
      const repeated = abbrs.filter((abbr) => abbr === abbrs[index]).length > 1;
      return [day.id, repeated ? dayAndDate(day.pickupAt) : abbrs[index]];
    })
  );
}

// The pickup-day form, in kitchen terms (like the pizza kitchen's DayForm): a
// date, a pickup time, and when orders close: a time on the same day or one
// to three days before. A deadline that doesn't fit that (a week ahead, say)
// is kept as an explicit date.
export type CloseOn = "0" | "1" | "2" | "3" | "date";

export type DayFormValues = {
  date: string; // "2026-12-17"
  pickupTime: string; // "12:00"
  closeTime: string; // "21:00"
  closeOn: CloseOn;
  closeDate: string; // only used when closeOn is "date"
};

export const CLOSE_ON_OPTIONS: Array<{ value: CloseOn; label: string }> = [
  { value: "0", label: "Same day" },
  { value: "1", label: "Day before" },
  { value: "2", label: "2 days before" },
  { value: "3", label: "3 days before" },
  { value: "date", label: "Another date…" },
];

// Calendar-date math in UTC, so a daylight-saving change never moves a date.
function plainDate(date: string): DateTime {
  return DateTime.fromISO(date, { zone: "utc", locale: "en-US" });
}

function shiftDate(date: string, days: number): string {
  return plainDate(date).plus({ days }).toISODate() ?? "";
}

function daysBetween(earlier: string, later: string): number {
  return Math.round(plainDate(later).diff(plainDate(earlier), "days").days);
}

function closeOnFor(daysBefore: number): CloseOn {
  return daysBefore >= 0 && daysBefore <= 3
    ? (String(daysBefore) as CloseOn)
    : "date";
}

/** The date orders close on: "2026-12-16", or "" until the form has a date. */
export function closeDateOf(values: DayFormValues): string {
  if (values.closeOn === "date") return values.closeDate;
  if (!plainDate(values.date).isValid) return "";
  return shiftDate(values.date, -Number(values.closeOn));
}

export function valuesFromDay(day: {
  pickupAt: string;
  orderDeadlineAt: string;
}): DayFormValues {
  const pickup = shopTime(day.pickupAt);
  const deadline = shopTime(day.orderDeadlineAt);
  const date = pickup.toISODate() ?? "";
  const closeDate = deadline.toISODate() ?? "";
  return {
    date,
    pickupTime: pickup.toFormat("HH:mm"),
    closeTime: deadline.toFormat("HH:mm"),
    closeOn: closeOnFor(daysBetween(closeDate, date)),
    closeDate,
  };
}

/**
 * A new day starts two days after the last one, at the same times. The first
 * day of a menu is the week's Thursday at noon, closing the shop's lead time
 * before that (Settings → leadtime hours).
 */
export function valuesForNewDay({
  pickupDays,
  leadtimeHours,
  defaultPickupDate,
}: {
  pickupDays: Array<{ pickupAt: string; orderDeadlineAt: string }>;
  leadtimeHours: number | null;
  defaultPickupDate?: string | null;
}): DayFormValues {
  const last = [...pickupDays].sort(
    (a, b) => shopTime(a.pickupAt).toMillis() - shopTime(b.pickupAt).toMillis()
  )[pickupDays.length - 1];
  if (last) {
    const values = valuesFromDay(last);
    return {
      ...values,
      date: shiftDate(values.date, 2),
      closeDate: shiftDate(values.closeDate, 2),
    };
  }

  const date =
    defaultPickupDate && plainDate(defaultPickupDate).isValid
      ? defaultPickupDate
      : (DateTime.now().plus({ days: 1 }).toISODate() ?? "");
  const pickupTime = "12:00";
  const deadline = DateTime.fromISO(`${date}T${pickupTime}`, {
    zone: "utc",
  }).minus({ hours: leadtimeHours || 27 });
  const closeDate = deadline.toISODate() ?? "";
  return {
    date,
    pickupTime,
    closeTime: deadline.toFormat("HH:mm"),
    closeOn: closeOnFor(daysBetween(closeDate, date)),
    closeDate,
  };
}

export type DayFormErrors = Partial<
  Record<"date" | "pickupTime" | "closeTime" | "closeDate", string>
>;

const TIME = /^\d{2}:\d{2}$/;

export function validateDay(values: DayFormValues): DayFormErrors {
  const errors: DayFormErrors = {};
  if (!plainDate(values.date).isValid) errors.date = "Pick a date.";
  if (!TIME.test(values.pickupTime)) {
    errors.pickupTime = "Set a pickup time.";
  }
  if (!TIME.test(values.closeTime)) {
    errors.closeTime = "Set the time orders close.";
  }
  if (values.closeOn === "date" && !plainDate(values.closeDate).isValid) {
    errors.closeDate = "Pick the date orders close.";
  }
  if (Object.keys(errors).length > 0) return errors;

  const payload = toPayload(values);
  // "2026-12-16T21:00" < "2026-12-17T12:00": ISO strings sort by time
  if (payload.orderDeadlineAt >= payload.pickupAt) {
    errors.closeTime = "Orders need to close before pickup.";
  }
  return errors;
}

/** What the server takes: shop wall-clock times, no zone. */
export function toPayload(values: DayFormValues): {
  pickupAt: string;
  orderDeadlineAt: string;
} {
  return {
    pickupAt: `${values.date}T${values.pickupTime}`,
    orderDeadlineAt: `${closeDateOf(values)}T${values.closeTime}`,
  };
}

/** "Pickup Thu, Dec 17 at 12p · orders close Wed, Dec 16 at 9p" */
export function describeDay(values: DayFormValues): string | null {
  if (Object.keys(validateDay(values)).length > 0) return null;
  const { pickupAt, orderDeadlineAt } = toPayload(values);
  return `Pickup ${dayAndTime(pickupAt)} · orders close ${dayAndTime(orderDeadlineAt)}`;
}
