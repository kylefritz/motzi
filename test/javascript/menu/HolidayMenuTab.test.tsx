import React from "react";
import { expect, mock, test } from "bun:test";
import { render, screen } from "@testing-library/react";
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
