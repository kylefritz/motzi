import React from "react";
import { expect, mock, test } from "bun:test";
import { fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import HolidayMenuTab from "menu/HolidayMenuTab";
import { SettingsContext } from "menu/Contexts";
import mockMenuJson from "./mockMenuJson";

function renderHolidayMenuTab({
  order: withOrder = true,
  user: withUser = true,
  handleCreateOrder = mock(() => Promise.resolve()),
}: {
  order?: boolean;
  user?: boolean;
  handleCreateOrder?: ReturnType<typeof mock>;
} = {}) {
  window.gon = { stripeApiKey: "no-such-key" };
  const data = mockMenuJson({ order: withOrder, user: withUser });
  const { menu, user, order, bundles } = data;

  const utils = render(
    <SettingsContext.Provider value={{ showCredits: true, bundles }}>
      <HolidayMenuTab
        handleCreateOrder={handleCreateOrder}
        menu={menu}
        order={order}
        user={user}
      />
    </SettingsContext.Provider>
  );

  return { ...utils, handleCreateOrder, data };
}

test("shows confirmation when order exists", () => {
  renderHolidayMenuTab();
  expect(screen.getByText("We've got your order!")).toBeTruthy();
});

test("shows card payment form when no order exists", () => {
  renderHolidayMenuTab({ order: false });
  expect(screen.queryByText("We've got your order!")).toBeNull();
  // Holiday menu uses Marketplace with card payment
  expect(screen.getByTestId("payment-element")).toBeTruthy();
});

test("shows USD prices, not credits, in holiday menu", () => {
  renderHolidayMenuTab({ order: false });
  // Items should show dollar prices, not credit amounts
  expect(screen.getByText("$3.00")).toBeTruthy();
  expect(screen.queryByText("1 credit")).toBeNull();
});

test("Edit Order opens the order form", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock(() => Promise.resolve());
  renderHolidayMenuTab({ handleCreateOrder });

  // Step 1: Confirmation is showing
  expect(screen.getByText("We've got your order!")).toBeTruthy();

  // Step 2: Click edit to enter editing mode
  await user.click(screen.getByRole("button", { name: "Edit Order" }));

  // Now the order form shows, filled in; saving a change never takes a card
  expect(screen.queryByText("We've got your order!")).toBeNull();
  expect(screen.getByRole("button", { name: "Save changes" })).toBeTruthy();
  expect(screen.queryByTestId("payment-element")).toBeNull();
});

// Members from their menu-email link chose $0 (pay what you can) and typed
// their own email; with no uid in the request the server refused them as if
// they were strangers (error_events #4157, #4158, #4165, #4169).
async function checkOutAtZero(user: ReturnType<typeof userEvent.setup>) {
  await user.click(screen.getByTestId("pickup-day-4-1"));
  await user.click(screen.getByTestId("add-to-cart-4"));
  const priceInput = screen.getByLabelText<HTMLInputElement>("Price");
  expect(priceInput.value).toBe("2");
  // the cart's price is the default; nothing says $0 yet
  expect(screen.queryByTestId("paying-nothing")).toBeNull();
  expect(screen.queryByRole("button", { name: "Submit Order" })).toBeNull();

  fireEvent.change(priceInput, { target: { value: "0" } });
  fireEvent.blur(priceInput, { target: { value: "0" } });
  expect(screen.getByTestId("paying-nothing").textContent).toContain(
    "You're paying $0"
  );

  await user.type(screen.getByLabelText("First Name"), "Holly");
  await user.type(screen.getByLabelText("Last Name"), "Member");
  await user.type(screen.getByLabelText("Email"), "kyle@example.com");
  await user.type(screen.getByLabelText("Phone"), "5550100");
  await user.click(screen.getByRole("button", { name: "Submit Order" }));
}

test("error_events #4157: a member's $0 checkout carries their uid", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock(() => Promise.resolve());
  renderHolidayMenuTab({ order: false, handleCreateOrder });

  await checkOutAtZero(user);

  expect(handleCreateOrder).toHaveBeenCalledTimes(1);
  const [sent] = handleCreateOrder.mock.calls[0] as unknown as [
    Record<string, unknown>,
  ];
  expect(sent).toMatchObject({
    uid: "fake_hashid",
    email: "kyle@example.com",
    price: 0,
    cart: [{ itemId: 4, quantity: 1, pickupDayId: 1 }],
  });
});

test("a guest's $0 checkout has no uid", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock(() => Promise.resolve());
  renderHolidayMenuTab({ order: false, user: false, handleCreateOrder });

  await checkOutAtZero(user);

  expect(handleCreateOrder).toHaveBeenCalledTimes(1);
  const [sent] = handleCreateOrder.mock.calls[0] as unknown as [
    Record<string, unknown>,
  ];
  expect(sent.price).toBe(0);
  expect("uid" in sent).toBe(false);
});

test("at $0 with credits that could pay, the note points to Apply credits", async () => {
  const user = userEvent.setup();
  renderHolidayMenuTab({ order: false });

  // a subscriber bread: the member's credits can pay for it
  await user.click(screen.getByTestId("pickup-day-3-1"));
  await user.click(screen.getByTestId("add-to-cart-3"));
  expect(screen.getByTestId("apply-credits")).toBeTruthy();
  // credits are on by default; the hint is for a member who turned them off
  await user.click(screen.getByLabelText(/Apply credits/));

  const priceInput = screen.getByLabelText<HTMLInputElement>("Price");
  fireEvent.change(priceInput, { target: { value: "0" } });
  fireEvent.blur(priceInput, { target: { value: "0" } });
  expect(screen.getByTestId("paying-nothing").textContent).toContain(
    "check “Apply credits” above"
  );
});

test("at $0 with nothing credits can pay for, no Apply credits hint", async () => {
  const user = userEvent.setup();
  renderHolidayMenuTab({ order: false });

  await user.click(screen.getByTestId("pickup-day-4-1"));
  await user.click(screen.getByTestId("add-to-cart-4"));
  const priceInput = screen.getByLabelText<HTMLInputElement>("Price");
  fireEvent.change(priceInput, { target: { value: "0" } });
  fireEvent.blur(priceInput, { target: { value: "0" } });
  expect(screen.getByTestId("paying-nothing").textContent).not.toContain(
    "Apply credits"
  );
});

// error_events #4145, #4146, #4147, #4148: a guest paid with a member's email,
// got the order back without the member, and every "Edit Order" save was a
// 401 "not your order". Only the owner can change it, so the guest is asked
// to sign in instead.
test("a guest's order has no Edit Order button, only a way to sign in", () => {
  renderHolidayMenuTab({ user: false });
  expect(screen.getByText("We've got your order!")).toBeTruthy();
  expect(screen.queryByRole("button", { name: "Edit Order" })).toBeNull();
  const signIn = screen.getByRole("link", { name: "Sign in" });
  expect(signIn.getAttribute("href")).toBe("/users/sign_in");
});

test("a member's order has no sign-in line", () => {
  renderHolidayMenuTab();
  expect(screen.queryByRole("link", { name: "Sign in" })).toBeNull();
});

// Russell, 12/18: a member's holiday order was paid with credits; adding a
// card-only special to it was refused, and the cart showed every line in
// dollars as if the card would pay for all of it. Now the edit says what
// goes on the card, and takes it.
test("adding a card-only item to a credits order shows what goes on the card, and takes it", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock(() => Promise.resolve());
  window.gon = { stripeApiKey: "no-such-key" };
  const data = mockMenuJson({ user: { credits: 0 } });
  const order = {
    ...data.order!,
    items: data.order!.items.map((item) => ({
      ...item,
      paidWithCredits: true,
    })),
  };
  render(
    <SettingsContext.Provider
      value={{ showCredits: true, bundles: data.bundles }}
    >
      <HolidayMenuTab
        handleCreateOrder={handleCreateOrder}
        menu={data.menu}
        order={order}
        user={data.user}
      />
    </SettingsContext.Provider>
  );

  await user.click(screen.getByRole("button", { name: "Edit Order" }));
  // nothing added yet: the credits still cover it, no card, and the total
  // is in credits rather than every line in dollars
  expect(screen.getByRole("button", { name: "Save changes" })).toBeTruthy();
  expect(screen.queryByTestId("payment-element")).toBeNull();
  expect(screen.getByText("3 credits")).toBeTruthy();

  await user.click(screen.getByTestId("pickup-day-4-1"));
  await user.click(screen.getByTestId("add-to-cart-4"));

  expect(screen.getByTestId("edit-card-due").textContent).toBe(
    "3 credits pay for Baguette, Classic. $2.00 for Marketplace only item goes on your card when you save."
  );
  expect(screen.getByText("3 credits + $2.00 on card")).toBeTruthy();
  expect(screen.queryByRole("button", { name: "Save changes" })).toBeNull();
  expect(screen.getByTestId("payment-element")).toBeTruthy();
});
