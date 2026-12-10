// The one-line status under each item in the builder's list, e.g.
// "Thu, Sat · Subscribers + Marketplace · limit 12/day" or
// "Thu only · Marketplace only · fixed price · 20 per week".
import type { AdminMenuItem, AdminPickupDay } from "../../../types/api";
import { dayLabels } from "./shopTime";

type ItemDay = AdminMenuItem["pickupDays"][number];

/** The item's row for a menu pickup day, if it's offered that day. */
export function itemDayFor(
  item: Pick<AdminMenuItem, "pickupDays">,
  pickupDay: AdminPickupDay
): ItemDay | undefined {
  return item.pickupDays.find((day) => day.pickupDayId === pickupDay.id);
}

function daysPart(item: AdminMenuItem, pickupDays: AdminPickupDay[]): string {
  const labels = dayLabels(pickupDays);
  const offered = pickupDays.filter((day) => itemDayFor(item, day));
  if (offered.length === 0) return "No pickup days";
  const names = offered.map((day) => labels.get(day.id)).join(", ");
  return offered.length === 1 && pickupDays.length > 1
    ? `${names} only`
    : names;
}

function audiencePart(item: AdminMenuItem): string {
  if (item.subscriber && item.marketplace) return "Subscribers + Marketplace";
  if (item.subscriber) return "Subscribers only";
  if (item.marketplace) return "Marketplace only";
  return "Hidden from everyone";
}

function limitPart(
  item: AdminMenuItem,
  pickupDays: AdminPickupDay[]
): string | null {
  if (item.limitType === "week") {
    return item.weeklyLimit === null ? null : `${item.weeklyLimit} per week`;
  }
  const labels = dayLabels(pickupDays);
  const offered = pickupDays
    .map((day) => ({ day, itemDay: itemDayFor(item, day) }))
    .filter((row): row is { day: AdminPickupDay; itemDay: ItemDay } =>
      Boolean(row.itemDay)
    );
  const limits = offered.map((row) => row.itemDay.limit);
  if (limits.every((limit) => limit === null)) return null;
  if (limits.every((limit) => limit === limits[0])) {
    return `limit ${limits[0]}/day`;
  }
  return `limit ${offered
    .map(
      ({ day, itemDay }) => `${labels.get(day.id)} ${itemDay.limit ?? "none"}`
    )
    .join(", ")}`;
}

export function itemSummary(
  item: AdminMenuItem,
  pickupDays: AdminPickupDay[]
): string {
  return [
    daysPart(item, pickupDays),
    audiencePart(item),
    item.payWhatYouCan ? null : "fixed price",
    limitPart(item, pickupDays),
  ]
    .filter(Boolean)
    .join(" · ");
}

/** "$5.00 · 1 credit" */
export function priceAndCredits(
  item: { price: number; credits: number },
  formatMoney: (amount: number) => string
): string {
  const credits = item.credits === 1 ? "1 credit" : `${item.credits} credits`;
  return `${formatMoney(item.price)} · ${credits}`;
}

/** The order the server lists items in (Menu#sorted_menu_items). */
export function sortMenuItems(items: AdminMenuItem[]): AdminMenuItem[] {
  return [...items].sort(
    (a, b) =>
      (a.sortOrder ?? 1000) - (b.sortOrder ?? 1000) ||
      a.menuItemId - b.menuItemId
  );
}

/**
 * The sort orders to save when the item at `index` moves by `delta` (-1 up,
 * +1 down). A menu numbered in order swaps the two numbers; anything else
 * (blank or repeated sort orders) is renumbered 1..n in the new order.
 */
export function reorderChanges(
  items: AdminMenuItem[],
  index: number,
  delta: -1 | 1
): Array<{ menuItemId: number; sortOrder: number }> {
  const target = index + delta;
  if (index < 0 || target < 0 || index >= items.length) return [];
  if (target >= items.length) return [];

  const orders = items.map((item) => item.sortOrder);
  const numbered = orders.every(
    (order, i) => order !== null && (i === 0 || order > (orders[i - 1] ?? 0))
  );
  if (numbered) {
    return [
      { menuItemId: items[index].menuItemId, sortOrder: orders[target] ?? 0 },
      { menuItemId: items[target].menuItemId, sortOrder: orders[index] ?? 0 },
    ];
  }

  const next = [...items];
  [next[index], next[target]] = [next[target], next[index]];
  return next
    .map((item, i) => ({ item, sortOrder: i + 1 }))
    .filter(({ item, sortOrder }) => item.sortOrder !== sortOrder)
    .map(({ item, sortOrder }) => ({ menuItemId: item.menuItemId, sortOrder }));
}
