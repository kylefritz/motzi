// Date helpers for pickup days and deadlines, in the bakery's own clock.
//
// The server sends every time with the shop's UTC offset
// ("2026-12-17T15:00:00.000-05:00"). setZone keeps that offset, so a member
// whose phone is set to another zone still reads "pickup after 3p" and the
// right weekday, not their local time (the builder's shopTime does the same).
// Comparisons with now go through toMillis, which the zone doesn't change.
//
// Locale is pinned to en-US: callers switch on English weekday names
// (shortDay) and the UI copy is English, so a browser set to another
// language must not localize "Wednesday".
import { DateTime } from "luxon";

export function parse(iso: string): DateTime {
  return DateTime.fromISO(iso, { setZone: true, locale: "en-US" });
}

/** "Wednesday" */
export function weekday(iso: string): string {
  return parse(iso).toFormat("cccc");
}

/** "Wed, Oct 21" */
export function shortDate(dt: DateTime): string {
  return dt.toFormat("ccc, LLL d");
}

/** "3p", "9a", "3:30p" */
export function shortTime(dt: DateTime): string {
  const hourMinutes = dt.minute === 0 ? dt.toFormat("h") : dt.toFormat("h:mm");
  return hourMinutes + (dt.hour < 12 ? "a" : "p");
}

/** Value for an <input type="datetime-local">: "2026-10-21T15:00" */
export function toDateTimeLocal(dt: DateTime): string {
  return dt.toFormat("yyyy-LL-dd'T'HH:mm");
}

export function isPast(iso: string): boolean {
  return DateTime.now().toMillis() > parse(iso).toMillis();
}

/**
 * Do a menu's pickup days need their dates? Yes when they fall in more than
 * one calendar week (Mon–Sun): a holiday menu's Thu, Fri, Sat and the next
 * Wednesday, or two Thursdays. A usual Thu–Sat week reads fine without.
 */
export function needsDates(isos: string[]): boolean {
  const weeks = new Set(
    isos.map((iso) => {
      const dt = parse(iso);
      return `${dt.weekYear}-${dt.weekNumber}`;
    })
  );
  return weeks.size > 1;
}

/** "Wed", "Wed 12/23" (withDate), "Wednesday", "Wednesday 12/23" (long) */
export function dayLabel(
  iso: string,
  {
    withDate = false,
    long = false,
  }: { withDate?: boolean; long?: boolean } = {}
): string {
  const dt = parse(iso);
  const day = long ? dt.toFormat("cccc") : dt.toFormat("ccc");
  return withDate ? `${day} ${dt.toFormat("M/d")}` : day;
}
