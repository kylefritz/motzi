import React from "react";
import { expect, mock, test } from "bun:test";
import { act, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import "./stripeMock";
import HolidayMenuTab from "menu/HolidayMenuTab";
import { SettingsContext } from "menu/Contexts";
import { canApplyCredits, splitCart } from "menu/creditSplit";
import mockMenuJson from "./mockMenuJson";
import type {
  ApplyCreditsOrderRequest,
  MenuUser,
  SaveOrder,
} from "../../../app/javascript/types/api";

// The holiday menu's "Apply credits" (mockMenuJson's items): Baguette (id 3,
// $3, 1 credit) and Classic (id 1, $4, 2 credits) are subscriber items;
// "Marketplace only item" (id 4, $2) isn't, so it always goes on the card.

function renderHoliday(user: Partial<MenuUser> | false) {
  window.gon = { stripeApiKey: "no-such-key" };
  const handleCreateOrder = mock(
    (_order: ApplyCreditsOrderRequest): Promise<unknown> => Promise.resolve()
  );
  const {
    menu,
    user: menuUser,
    bundles,
  } = mockMenuJson({
    order: false,
    user,
  });
  render(
    <SettingsContext.Provider value={{ showCredits: true, bundles }}>
      <HolidayMenuTab
        // these tests only send ApplyCreditsOrderRequests
        handleCreateOrder={handleCreateOrder as SaveOrder}
        menu={menu}
        order={null}
        user={menuUser}
      />
    </SettingsContext.Provider>
  );
  return { handleCreateOrder, items: menu.items };
}

async function add(user: ReturnType<typeof userEvent.setup>, itemId: number) {
  await user.click(screen.getByTestId(`pickup-day-${itemId}-1`));
  await user.click(screen.getByTestId(`add-to-cart-${itemId}`));
}

const items = () => mockMenuJson({ order: false }).menu.items;

test("splitCart: credits pay for subscriber items in cart order; a line can split", () => {
  const cart = [
    { itemId: 4, quantity: 1, pickupDayId: 1 },
    { itemId: 3, quantity: 3, pickupDayId: 1 },
    { itemId: 1, quantity: 1, pickupDayId: 1 },
  ];
  const split = splitCart({ cart, items: items(), balance: 2 });
  expect(split.creditsApplied).toBe(2);
  expect(split.creditCart).toEqual([
    { itemId: 3, quantity: 2, pickupDayId: 1 },
  ]);
  expect(split.cardCart).toEqual([
    { itemId: 4, quantity: 1, pickupDayId: 1 },
    { itemId: 3, quantity: 1, pickupDayId: 1 },
    { itemId: 1, quantity: 1, pickupDayId: 1 },
  ]);
});

test("canApplyCredits: only with credits and something they can pay for", () => {
  const baguette = [{ itemId: 3, quantity: 1, pickupDayId: 1 }];
  const classic = [{ itemId: 1, quantity: 1, pickupDayId: 1 }];
  const cardOnly = [{ itemId: 4, quantity: 1, pickupDayId: 1 }];
  const payItForward = [{ itemId: -1, quantity: 1 }];
  const all = items();

  expect(canApplyCredits({ cart: baguette, items: all, balance: 5 })).toBe(
    true
  );
  // a guest, or a member with no credits
  expect(canApplyCredits({ cart: baguette, items: all, balance: null })).toBe(
    false
  );
  expect(canApplyCredits({ cart: baguette, items: all, balance: 0 })).toBe(
    false
  );
  // nothing in the cart credits can pay for
  expect(canApplyCredits({ cart: cardOnly, items: all, balance: 5 })).toBe(
    false
  );
  expect(canApplyCredits({ cart: payItForward, items: all, balance: 5 })).toBe(
    false
  );
  expect(canApplyCredits({ cart: [], items: all, balance: 5 })).toBe(false);
  // a 2-credit Classic with 1 credit left
  expect(canApplyCredits({ cart: classic, items: all, balance: 1 })).toBe(
    false
  );
});

test("the checkbox is hidden for a guest", async () => {
  const user = userEvent.setup();
  renderHoliday(false);
  await add(user, 3);
  expect(screen.queryByTestId("apply-credits")).toBeNull();
  expect(screen.getByLabelText("Email")).toBeTruthy();
});

test("the checkbox is hidden for a member with no credits", async () => {
  const user = userEvent.setup();
  renderHoliday({ credits: 0 });
  await add(user, 3);
  expect(screen.queryByTestId("apply-credits")).toBeNull();
});

test("the checkbox shows, checked, once the cart has something credits can pay for", async () => {
  const user = userEvent.setup();
  renderHoliday({ credits: 9 });

  await add(user, 4);
  expect(screen.queryByTestId("apply-credits")).toBeNull();

  await add(user, 3);
  expect(screen.getByTestId("apply-credits")).toBeTruthy();
  expect(screen.getByText("(you have 9 credits)")).toBeTruthy();
  // on by default: credits are used without asking
  expect(screen.getByLabelText<HTMLInputElement>(/Apply credits/).checked).toBe(
    true
  );
  expect(screen.getByTestId("credit-split").textContent).toContain(
    "1 credit applied"
  );
  expect(screen.queryByLabelText("Email")).toBeNull();
});

test("unchecking sticks as more items are added", async () => {
  const user = userEvent.setup();
  renderHoliday({ credits: 9 });

  await add(user, 3);
  await user.click(screen.getByLabelText(/Apply credits/));
  // a card checkout as before
  expect(screen.queryByTestId("credit-split")).toBeNull();
  expect(screen.getByLabelText("Email")).toBeTruthy();

  // another bread credits could pay for: still the member's choice
  await add(user, 1);
  expect(screen.getByLabelText<HTMLInputElement>(/Apply credits/).checked).toBe(
    false
  );
  expect(screen.queryByTestId("credit-split")).toBeNull();
  expect((screen.getByLabelText("Price") as HTMLInputElement).value).toBe("7");

  // and checking it again applies them
  await user.click(screen.getByLabelText(/Apply credits/));
  expect(screen.getByTestId("credit-split").textContent).toContain(
    "3 credits applied"
  );
});

test("mixed: shows the split, and sends it with the card payment", async () => {
  const user = userEvent.setup();
  const { handleCreateOrder } = renderHoliday({ credits: 9 });

  await add(user, 3);
  await add(user, 4);
  // Apply credits is on by default

  const split = screen.getByTestId("credit-split");
  expect(split.textContent).toContain("1 credit applied");
  expect(split.textContent).toContain("$2.00 on card");
  // signed in: no account form
  expect(screen.queryByLabelText("Email")).toBeNull();
  expect((screen.getByLabelText("Price") as HTMLInputElement).value).toBe("2");

  await user.type(screen.getByTestId("payment-element"), "4242");
  const pay = screen.getByRole<HTMLButtonElement>("button", {
    name: "Charge credit card $2.00",
  });
  await waitFor(() => expect(pay.disabled).toBe(false));
  await act(async () => {
    await user.click(pay);
  });

  await waitFor(() => expect(handleCreateOrder).toHaveBeenCalledTimes(1));
  const order = handleCreateOrder.mock.calls[0][0];
  expect(order.applyCredits).toBe(true);
  expect(order.creditsApplied).toBe(1);
  expect(order.price).toBe(2);
  expect(order.confirmationTokenId).toBe("ctoken_test");
  expect("email" in order).toBe(false);
  // names the member for a ?uid= link visit (not signed in)
  expect(order.uid).toBe("fake_hashid");
  expect(order.cart).toHaveLength(2);
});

test("all credits: nothing on the card, and no card form", async () => {
  const user = userEvent.setup();
  const { handleCreateOrder } = renderHoliday({ credits: 9 });

  await add(user, 3);
  await add(user, 1);
  // Apply credits is on by default

  const split = screen.getByTestId("credit-split");
  expect(split.textContent).toContain("3 credits applied");
  expect(split.textContent).toContain("Nothing on your card");
  expect(screen.queryByTestId("payment-element")).toBeNull();
  expect(screen.queryByLabelText("Price")).toBeNull();

  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Submit Order" }));
  });
  await waitFor(() => expect(handleCreateOrder).toHaveBeenCalledTimes(1));
  const order = handleCreateOrder.mock.calls[0][0];
  expect(order.applyCredits).toBe(true);
  expect(order.creditsApplied).toBe(3);
  expect(order.price).toBe(0);
  expect(order.confirmationTokenId).toBeUndefined();
  expect(order.uid).toBe("fake_hashid");
});

test("a short balance: credits cover what they can, the rest goes on the card", async () => {
  const user = userEvent.setup();
  renderHoliday({ credits: 1 });

  // Classic needs 2 credits, Baguette 1
  await add(user, 1);
  await add(user, 3);
  // Apply credits is on by default

  const split = screen.getByTestId("credit-split");
  expect(split.textContent).toContain("1 credit applied");
  expect(split.textContent).toContain("$4.00 on card");

  // unchecking goes back to the whole cart by card
  await user.click(screen.getByLabelText(/Apply credits/));
  expect(screen.queryByTestId("credit-split")).toBeNull();
  expect((screen.getByLabelText("Price") as HTMLInputElement).value).toBe("7");
});
