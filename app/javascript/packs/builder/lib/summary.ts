// What an item's row says about it in words: its days ("Thu, Sat"), who can
// order ("Marketplace only") and its limit ("Limit 12 a day", "Sold out").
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

export function daysPart(
  item: AdminMenuItem,
  pickupDays: AdminPickupDay[]
): string {
  const labels = dayLabels(pickupDays);
  const offered = pickupDays.filter((day) => itemDayFor(item, day));
  if (offered.length === 0) return "No pickup days";
  const names = offered.map((day) => labels.get(day.id)).join(", ");
  return offered.length === 1 && pickupDays.length > 1
    ? `${names} only`
    : names;
}

export function audiencePart(item: AdminMenuItem): string {
  if (item.subscriber && item.marketplace) return "Everyone";
  if (item.subscriber) return "Subscribers only";
  if (item.marketplace) return "Marketplace only";
  return "Hidden from everyone";
}

/** Whether anything caps how many can be ordered. Most items: no. */
export function hasLimit(item: AdminMenuItem): boolean {
  if (item.limitType === "week") return item.weeklyLimit !== null;
  return item.pickupDays.some((day) => day.limit !== null);
}

/**
 * The item's limit as short stamps, or none when it has no limit:
 * "Limit 12", "Limit 12 a day", "Thu limit 12" + "Sat sold out",
 * "Limit 20 a week", "Sold out".
 */
export function limitStamps(
  item: AdminMenuItem,
  pickupDays: AdminPickupDay[]
): string[] {
  if (item.limitType === "week") {
    if (item.weeklyLimit === null) return [];
    return [
      item.weeklyLimit === 0 ? "Sold out" : `Limit ${item.weeklyLimit} a week`,
    ];
  }
  const labels = dayLabels(pickupDays);
  const offered = pickupDays
    .map((day) => ({ day, itemDay: itemDayFor(item, day) }))
    .filter((row): row is { day: AdminPickupDay; itemDay: ItemDay } =>
      Boolean(row.itemDay)
    );
  const limited = offered.filter((row) => row.itemDay.limit !== null);
  if (limited.length === 0) return [];

  const first = limited[0].itemDay.limit;
  const sameEveryDay =
    limited.length === offered.length &&
    limited.every((row) => row.itemDay.limit === first);
  if (sameEveryDay) {
    if (first === 0) return ["Sold out"];
    return [offered.length === 1 ? `Limit ${first}` : `Limit ${first} a day`];
  }
  return limited.map(({ day, itemDay }) =>
    itemDay.limit === 0
      ? `${labels.get(day.id)} sold out`
      : `${labels.get(day.id)} limit ${itemDay.limit}`
  );
}

/** The whole row in words, for a screen reader: days, audience, exceptions. */
export function itemSummary(
  item: AdminMenuItem,
  pickupDays: AdminPickupDay[]
): string {
  return [
    daysPart(item, pickupDays),
    audiencePart(item),
    item.payWhatYouCan ? null : "fixed price",
    ...limitStamps(item, pickupDays),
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

/** The item's stock across every menu: "2 on hand", "Out of stock", or none. */
export function stockStamps(item: AdminMenuItem): string[] {
  if (item.stockLeft == null) return []; // null, or missing in an old tab
  return [item.stockLeft === 0 ? "Out of stock" : `${item.stockLeft} on hand`];
}
