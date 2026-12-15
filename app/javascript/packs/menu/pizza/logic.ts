// The Pizza tab's rules (#489), kept apart from the React so they're easy to
// test: how many pies a time fits, what each topping chip says, and what a
// pie costs in dollars or credits. The server checks all of it again under
// its locks (OrdersController); this is only so nobody picks what's gone.
import { parse, shortTime } from "../../../lib/dates";
import { roundCents } from "../../buy/pricing";
import type {
  MyPreorder,
  PreorderItem,
  PreorderModifier,
  PreorderPickupDay,
  PreorderResponse,
  PreorderSlot,
} from "../../../types/api";

// One pie in the cart: toppings are per pie, so each is its own cart line.
export type Pie = { key: number; itemId: number; modifierIds: number[] };

export type PayWith = "credits" | "card" | "comp";

const WORDS = [
  "zero",
  "one",
  "two",
  "three",
  "four",
  "five",
  "six",
  "seven",
  "eight",
  "nine",
  "ten",
  "eleven",
  "twelve",
  "thirteen",
  "fourteen",
  "fifteen",
];
// "two", "ten"; past fifteen, digits
export const numberWord = (n: number) => WORDS[n] ?? String(n);

// "Thu"
export const shortDay = (iso: string) => parse(iso).toFormat("ccc");
// "Thursday"
export const longDay = (iso: string) => parse(iso).toFormat("cccc");

// ["Thu", "Sat"] → "Thu & Sat"; ["Wed", "Thu", "Sat"] → "Wed, Thu & Sat"
export function joinAnd(words: string[]) {
  if (words.length < 2) return words.join("");
  return `${words.slice(0, -1).join(", ")} & ${words[words.length - 1]}`;
}

// "6:30p"
export const slotTime = (slot: PreorderSlot | string) =>
  shortTime(parse(typeof slot === "string" ? slot : slot.at));

// "Dec 17 · 6–8:30p"
export function dayWindow(day: PreorderPickupDay) {
  const date = parse(day.pickupAt).toFormat("LLL d");
  if (!day.pickupEndAt) return `${date} · ${slotTime(day.pickupAt)}`;
  const start = shortTime(parse(day.pickupAt)).replace(/[ap]$/, "");
  return `${date} · ${start}–${slotTime(day.pickupEndAt)}`;
}

// The days pizza is here, for the Bread tab's card: "Thu & Sat"
export const pizzaDays = (data: PreorderResponse) =>
  joinAnd(data.pickupDays.map((d) => shortDay(d.pickupAt)));

// "6:20p, 1 of 2 spots open" or "6:00p, full", for a time chip
export function slotLabel(slot: PreorderSlot, capacity: number | null) {
  if (slot.remaining < 1) return `${slotTime(slot)}, full`;
  if (!capacity) return slotTime(slot);
  return `${slotTime(slot)}, ${slot.remaining} of ${capacity} ${
    capacity === 1 ? "spot" : "spots"
  } open`;
}

// How many pies one order may hold at a time: the slot's room, capped by the
// menu's most per order.
export function slotRoom(slot: PreorderSlot, maxPerOrder: number | null) {
  return Math.max(0, Math.min(slot.remaining, maxPerOrder ?? Infinity));
}

// Why the + stops: the time is the tighter limit, or the per-order cap is.
export function capReason(
  room: number,
  slot: PreorderSlot,
  maxPerOrder: number | null
) {
  if (maxPerOrder !== null && maxPerOrder <= slot.remaining) {
    return `${maxPerOrder} ${maxPerOrder === 1 ? "pie" : "pies"} per order`;
  }
  return room === 1
    ? "Your time fits one pie"
    : `Your time fits ${numberWord(room)} pies`;
}

const toppingsFor = (pie: Pie, modifiers: PreorderModifier[]) =>
  modifiers.filter((m) => pie.modifierIds.includes(m.id));

// A pie's dollars: the pizza plus its toppings, in whole cents. As floats
// 4.35 + 2.10 is 6.449999999999999 (sent to the server as the price), and
// 1.10 + 2.20 is 3.3000000000000003, more than the $3.30 paid for it.
export function pieDollars(
  pie: Pie,
  items: PreorderItem[],
  modifiers: PreorderModifier[]
) {
  const item = items.find((i) => i.id === pie.itemId);
  const toppings = toppingsFor(pie, modifiers).reduce((s, m) => s + m.price, 0);
  return roundCents((item?.price ?? 0) + toppings);
}

// A pie's credits (OrderPricing.preorder_credits): the pizza's credits plus
// its toppings' dollars at the pizza's credit value (price ÷ credits), rounded
// up. null when the pizza has no credit price.
export function pieCredits(
  pie: Pie,
  items: PreorderItem[],
  modifiers: PreorderModifier[]
): number | null {
  const item = items.find((i) => i.id === pie.itemId);
  if (!item || item.credits <= 0 || item.price <= 0) return null;
  const toppingDollars = toppingsFor(pie, modifiers).reduce(
    (s, m) => s + m.price,
    0
  );
  // in cents, so $4 × 4 ÷ $30 doesn't pick up float error before ceil
  const extra = Math.ceil(
    (Math.round(toppingDollars * 100) * item.credits) /
      Math.round(item.price * 100)
  );
  return item.credits + extra;
}

export function orderTotals(
  pies: Pie[],
  items: PreorderItem[],
  modifiers: PreorderModifier[]
) {
  const dollars = roundCents(
    pies.reduce((s, p) => s + pieDollars(p, items, modifiers), 0)
  );
  const perPie = pies.map((p) => pieCredits(p, items, modifiers));
  const credits = perPie.every((c) => c !== null)
    ? perPie.reduce<number>((s, c) => s + (c ?? 0), 0)
    : null;
  return { dollars, credits };
}

// A pie the order being edited already paid for, at its price then
export type PaidLine = { itemId: number; modifierIds: number[]; price: number };

const pieKey = (itemId: number, modifierIds: number[]) =>
  `${itemId}:${[...modifierIds].sort((a, b) => a - b).join(",")}`;

// The dollars of a card order being edited. A pie the order already had (the
// same pizza with the same toppings) costs what was paid for it, so a price
// rise since doesn't stop a member moving it to another time; a new pie costs
// today's price. The server prices it the same way
// (OrdersController#reject_adding_to_paid_order!).
export function editTotal(
  pies: Pie[],
  items: PreorderItem[],
  modifiers: PreorderModifier[],
  paidFor: PaidLine[]
) {
  const paid = new Map(
    paidFor.map((line) => [pieKey(line.itemId, line.modifierIds), line.price])
  );
  return roundCents(
    pies.reduce(
      (s, p) =>
        s +
        (paid.get(pieKey(p.itemId, p.modifierIds)) ??
          pieDollars(p, items, modifiers)),
      0
    )
  );
}

// "$30", "$7.50"
export const dollars = (n: number) =>
  Number.isInteger(n) ? `$${n}` : `$${n.toFixed(2)}`;

// Toppings left on a pickup day before this cart: null is no limit
export function toppingRemaining(m: PreorderModifier, pickupDayId: number) {
  const day = m.pickupDays.find((d) => d.id === pickupDayId);
  return day ? day.remaining : m.remaining;
}

export type Chip = {
  on: boolean;
  disabled: boolean;
  crossedOut: boolean;
  sub: string;
  warn: boolean;
};

// What a topping chip under one pie says. Out tonight: 86'd or none left
// on the day. All taken: the rest are on this cart's other pies. "N left!"
// counts what this cart's other pies haven't taken, so picking or unpicking
// the chip doesn't change its own text (or its size).
//
// `held` is how many pies of the order being edited had this topping on this
// day: an 86'd topping may stay on that many pies, and go on no more (the
// server's rule, OrdersController#enforce_preorder_limits!).
export function chipState(
  m: PreorderModifier,
  pie: Pie,
  pies: Pie[],
  pickupDayId: number,
  held = 0
): Chip {
  const on = pie.modifierIds.includes(m.id);
  const remaining = toppingRemaining(m, pickupDayId);
  const usedByOthers = pies.filter(
    (p) => p.key !== pie.key && p.modifierIds.includes(m.id)
  ).length;
  const price = m.price > 0 ? `+${dollars(m.price)}` : "";
  if (!m.available || remaining === 0) {
    const disabled = !on && usedByOthers >= held;
    return {
      on,
      disabled,
      // one the order may keep isn't struck through, only where it's blocked
      crossedOut: held > 0 ? disabled : true,
      sub: held > 0 ? `Out tonight · ${held} on your order` : "Out tonight",
      warn: false,
    };
  }
  if (remaining !== null && !on && usedByOthers >= remaining) {
    return {
      on,
      disabled: true,
      crossedOut: true,
      sub: "All taken",
      warn: false,
    };
  }
  const left = remaining === null ? null : remaining - usedByOthers;
  if (left !== null && left <= 2) {
    return {
      on,
      disabled: false,
      crossedOut: false,
      sub: [price, `${left} left!`].filter(Boolean).join(" · "),
      warn: true,
    };
  }
  return { on, disabled: false, crossedOut: false, sub: price, warn: false };
}

// The pies of a booked order, as the form holds them: one per pie
export function piesOf(order: MyPreorder): Pie[] {
  const pies: Pie[] = [];
  order.items.forEach((line) => {
    for (let i = 0; i < line.quantity; i++) {
      pies.push({
        key: pies.length + 1,
        itemId: line.itemId,
        modifierIds: [...line.modifierIds],
      });
    }
  });
  return pies;
}

const sameTime = (a: string | null, b: string | null) =>
  !!a && !!b && parse(a).toMillis() === parse(b).toMillis();

// The menu as the order being edited sees it: its own pies give back their
// room at its time and the toppings they hold. Pizzas and toppings switched
// off since stay off; heldOn says how many of them the order may keep. The
// server counts the same way (OrdersController#enforce_preorder_limits!).
export function freeUp(
  data: PreorderResponse,
  order: MyPreorder
): PreorderResponse {
  const pies = piesOf(order);
  const dayId = order.pickupDayId;
  const toppingCount = (id: number) =>
    pies.filter((p) => p.modifierIds.includes(id)).length;
  const back = (remaining: number | null, n: number) =>
    remaining === null ? null : remaining + n;

  return {
    ...data,
    pickupDays: data.pickupDays.map((d) =>
      d.id !== dayId
        ? d
        : {
            ...d,
            slots: d.slots.map((s) =>
              sameTime(s.at, order.pickupSlotAt)
                ? { ...s, remaining: s.remaining + pies.length }
                : s
            ),
          }
    ),
    modifiers: data.modifiers.map((m) => {
      const n = toppingCount(m.id);
      if (!n) return m;
      // a weekly limit is shared by every night
      const weekly = m.limitPeriod === "week";
      const firstDayId = data.pickupDays[0]?.id;
      return {
        ...m,
        remaining:
          weekly || firstDayId === dayId ? back(m.remaining, n) : m.remaining,
        pickupDays: m.pickupDays.map((d) =>
          weekly || d.id === dayId
            ? { ...d, remaining: back(d.remaining, n) }
            : d
        ),
      };
    }),
  };
}

// What the order being edited holds on a pickup day: pies per pizza and per
// topping. A pizza switched off or a topping 86'd since may stay on that many
// pies, no more; on another day, none (the server counts per pickup day).
export function heldOn(order: MyPreorder | null | undefined, dayId?: number) {
  const items = new Map<number, number>();
  const toppings = new Map<number, number>();
  if (order && dayId !== undefined && order.pickupDayId === dayId) {
    piesOf(order).forEach((p) => {
      items.set(p.itemId, (items.get(p.itemId) ?? 0) + 1);
      p.modifierIds.forEach((id) =>
        toppings.set(id, (toppings.get(id) ?? 0) + 1)
      );
    });
  }
  return { items, toppings };
}

// Ordering during service: a night past its deadline may still take orders
// for times at least the menu's cutoff away (PickupDay#bookable_slot?). The
// times a member may pick now: the server's `bookable`, less any whose
// closesAt has passed since the page loaded. The order being edited keeps
// its own time; admins see every time.
export function openSlots(
  day: PreorderPickupDay,
  now: number,
  { admin = false, keep = null }: { admin?: boolean; keep?: string | null } = {}
) {
  if (admin) return day.slots;
  return day.slots.filter(
    (s) =>
      sameTime(s.at, keep) ||
      (s.bookable && (!s.closesAt || parse(s.closesAt).toMillis() > now))
  );
}

// "1:43", the time left to change an order placed during service
export function timeLeft(untilIso: string, now: number) {
  const secs = Math.max(
    0,
    Math.floor((parse(untilIso).toMillis() - now) / 1000)
  );
  return `${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, "0")}`;
}

// Still inside an order's grace period (null: no grace period, it follows
// the night's deadline)
export const inGrace = (untilIso: string | null, now: number) =>
  !!untilIso && parse(untilIso).toMillis() > now;
