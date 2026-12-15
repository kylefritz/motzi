import { expect, test } from "bun:test";
import { renderHook, act } from "@testing-library/react";

import { useCart } from "menu/Cart";

const thur = 1;
const sat = 2;

const basePickupAt = "2025-01-01T00:00:00Z";
const makePickupDays = (satRemaining: number | null) => [
  {
    id: thur,
    remaining: 10,
    pickupAt: basePickupAt,
    orderDeadlineAt: basePickupAt,
  },
  {
    id: sat,
    remaining: satRemaining ?? 0,
    pickupAt: basePickupAt,
    orderDeadlineAt: basePickupAt,
  },
];

const buildItem = (overrides = {}) => ({
  id: 0,
  name: "Item",
  description: "",
  price: 0,
  credits: 0,
  image: null,
  subscriber: false,
  marketplace: false,
  payWhatYouCan: true,
  pickupDays: makePickupDays(0),
  ...overrides,
});

const items = [
  buildItem({ id: 1, price: 1, credits: 100, pickupDays: makePickupDays(0) }),
  buildItem({
    id: 2,
    price: 10,
    credits: 10,
    pickupDays: makePickupDays(null),
  }),
  buildItem({ id: 3, price: 100, credits: 1, pickupDays: makePickupDays(NaN) }),
];

test("Order snapshot", () => {
  const { result } = renderHook(() => useCart({ items }));
  act(() => {
    result.current.addToCart({ id: 1, quantity: 1, pickupDayId: thur });
  });
  let midpoint: number | null = null;
  act(() => {
    midpoint = result.current.addToCart({
      id: 2,
      quantity: 3,
      pickupDayId: thur,
    });
  });
  expect(result.current.total.price).toStrictEqual(midpoint);

  act(() => {
    result.current.addToCart({ id: 3, quantity: 1, pickupDayId: sat });
  });
  let done: number | null = null;
  act(() => {
    done = result.current.addToCart({ id: 3, quantity: 2, pickupDayId: sat });
  });

  expect(result.current.total.price).toStrictEqual(done);
  expect(result.current.total).toStrictEqual({ credits: 133, price: 331 });
});

test("remove", () => {
  const { result } = renderHook(() => useCart({ items }));
  act(() => {
    result.current.addToCart({ id: 3, quantity: 2, pickupDayId: sat });
  });
  act(() => {
    result.current.addToCart({ id: 3, quantity: 1, pickupDayId: sat });
  });
  act(() => {
    result.current.addToCart({ id: 3, quantity: 3, pickupDayId: sat });
  });

  let totalAfterRm: number | null = null;
  act(() => {
    totalAfterRm = result.current.rmCartItem(3, 2, sat);
  });

  expect(result.current.total.price).toStrictEqual(totalAfterRm);
  expect(result.current.total).toStrictEqual({ credits: 4, price: 400 });
});

test("remaining", () => {
  const items = [
    buildItem({ id: 3, subscriber: true, pickupDays: makePickupDays(NaN) }),
    buildItem({ id: 1, subscriber: true, pickupDays: makePickupDays(0) }),
    buildItem({ id: 2, subscriber: true, pickupDays: makePickupDays(null) }),
    buildItem({
      id: -1,
      name: "PayItForward",
      pickupDays: [],
      subscriber: false,
      marketplace: false,
    }),
  ];

  const { result } = renderHook(() => useCart({ items }));

  act(() => {
    result.current.addToCart({ id: 1, quantity: 1, pickupDayId: thur });
  });
  expect(result.current.subscriberItems).toHaveLength(items.length - 1); // not pay it forward
  expect(result.current.subscriberItems.map(({ id }) => id)).toStrictEqual([
    3, 1, 2,
  ]);
  expect(result.current.subscriberItems[1].pickupDays[0].remaining).toBe(9);

  act(() => {
    result.current.addToCart({ id: 1, quantity: 1, pickupDayId: thur });
  });
  expect(result.current.subscriberItems[1].pickupDays[0].remaining).toBe(8);

  act(() => {
    result.current.addToCart({ id: 1, quantity: 3, pickupDayId: sat });
  });
  expect(result.current.subscriberItems[1].pickupDays[1].remaining).toBe(-3);

  act(() => {
    result.current.addToCart({ id: 2, quantity: 3, pickupDayId: sat });
  });
  expect(result.current.subscriberItems[2].pickupDays[1].remaining).toBe(-3);

  act(() => {
    result.current.addToCart({ id: 3, quantity: 3, pickupDayId: sat });
  });
  expect(result.current.subscriberItems.map(({ id }) => id)).toStrictEqual([
    3, 1, 2,
  ]);
  expect(result.current.subscriberItems[0].pickupDays[1].remaining).toBe(NaN);
});

test("no payItForward", () => {
  const items = [
    buildItem({ id: 3, marketplace: true, pickupDays: makePickupDays(0) }),
    buildItem({ id: 1, marketplace: true, pickupDays: makePickupDays(null) }),
    buildItem({ id: 2, marketplace: true, pickupDays: makePickupDays(NaN) }),
  ];

  const { result: no } = renderHook(() => useCart({ items }));
  expect(no.current.payItForward).toBeUndefined();

  const { result: yes } = renderHook(() =>
    useCart({
      items: [
        ...items,
        buildItem({
          id: -1,
          name: "PayItForward",
          pickupDays: [],
          subscriber: false,
          marketplace: false,
        }),
      ],
    })
  );
  expect(yes.current.payItForward).toBeDefined();
  expect(yes.current.payItForward.name).toMatch("PayItForward");
  expect(yes.current.marketplaceItems.map(({ id }) => id)).toStrictEqual([
    3, 1, 2,
  ]);
});

test("marketplaceItems vs subscriberItems", () => {
  const items = [
    buildItem({ id: 1, marketplace: true, pickupDays: makePickupDays(10) }),
    buildItem({ id: 2, marketplace: true, pickupDays: makePickupDays(10) }),
    buildItem({ id: 3, marketplace: true, pickupDays: makePickupDays(10) }),
    buildItem({ id: 4, subscriber: true, pickupDays: makePickupDays(10) }),
    buildItem({ id: 5, subscriber: true, pickupDays: makePickupDays(10) }),
  ];

  const {
    result: {
      current: { marketplaceItems, subscriberItems },
    },
  } = renderHook(() => useCart({ items }));

  expect(marketplaceItems.map(({ id }) => id)).toStrictEqual([1, 2, 3]);
  expect(subscriberItems.map(({ id }) => id)).toStrictEqual([4, 5]);
});

test("an order line whose pickup day was trimmed from the item is dropped, not thrown", () => {
  const [thurOnly] = makePickupDays(0);
  const items = [
    buildItem({
      id: 1,
      name: "Classic",
      credits: 1,
      subscriber: true,
      pickupDays: [thurOnly],
    }),
  ];
  const line = (quantity: number, pickupDayId: number) => ({
    itemId: 1,
    quantity,
    pickupDayId,
    pickupAt: basePickupAt,
    day: "Thursday",
    paidWithCredits: false,
  });
  const order = {
    id: 9,
    comments: null,
    stripeReceiptUrl: null,
    stripeChargeAmount: null,
    creditsUsed: 3,
    items: [line(1, thur), line(2, sat)],
  };

  const { result } = renderHook(() => useCart({ order, items }));

  expect(
    result.current.cart.map(({ quantity, pickupDayId }) => [
      quantity,
      pickupDayId,
    ])
  ).toStrictEqual([[1, thur]]);
  expect(
    result.current.removedItems.map(({ quantity, pickupDayId }) => [
      quantity,
      pickupDayId,
    ])
  ).toStrictEqual([[2, sat]]);
  expect(result.current.total.credits).toBe(1);
  expect(result.current.subscriberItems[0].pickupDays[0].remaining).toBe(9);

  // the note outlives later cart changes
  act(() => {
    result.current.addToCart({ id: 1, quantity: 1, pickupDayId: thur });
  });
  expect(result.current.cart).toHaveLength(2);
  expect(result.current.removedItems).toHaveLength(1);
  act(() => {
    result.current.rmCartItem(1, 1, thur);
  });
  expect(result.current.cart).toHaveLength(1);
  expect(result.current.removedItems).toHaveLength(1);
});

test("cart total is rounded to cents", () => {
  const items = [buildItem({ id: 1, price: 0.6 })];
  const { result } = renderHook(() => useCart({ items }));
  let price = null as number | null;
  act(() => {
    price = result.current.addToCart({ id: 1, quantity: 3, pickupDayId: thur });
  });
  expect(price as number | null).toBe(1.8); // 3 × 0.6 is 1.7999999999999998 as a float
  expect(result.current.total.price).toBe(1.8);
});

// A second tap on the same × (or a line that already left) finds nothing;
// splice(-1, 1) used to drop the cart's last line instead.
test("removing a line that isn't in the cart leaves the cart alone", () => {
  const { result } = renderHook(() => useCart({ items }));
  act(() => {
    result.current.addToCart({ id: 2, quantity: 1, pickupDayId: thur });
  });
  act(() => {
    result.current.addToCart({ id: 3, quantity: 1, pickupDayId: sat });
  });

  let price = null as number | null;
  act(() => {
    price = result.current.rmCartItem(1, 1, thur);
  });

  expect(result.current.cart).toHaveLength(2);
  expect(result.current.total).toStrictEqual({ credits: 11, price: 110 });
  expect(price).toBe(110);
});
