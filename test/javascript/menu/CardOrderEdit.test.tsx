// Changing a card-paid bread or holiday order (#489): Edit Order shows for
// it, the form never asks for a card, and the new cart may cost no more
// than the old one. The server checks the same
// (OrdersController#reject_adding_to_paid_order!).
import React from "react";
import { afterEach, expect, mock, test } from "bun:test";
import { act, cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import Layout from "menu/Layout";
import Order from "menu/Order";
import { SettingsContext } from "menu/Contexts";
import mockMenuJson from "./mockMenuJson";
import type { MenuOrder, SaveOrder } from "../../../app/javascript/types/api";

afterEach(cleanup);

// Baguette $3 + Classic $4, paid by card
function cardData() {
  const data = mockMenuJson();
  const order: MenuOrder = { ...data.order!, stripeChargeAmount: 7 };
  return { ...data, order };
}

function renderEditing(handleCreateOrder: SaveOrder) {
  window.gon = { stripeApiKey: "no-such-key" };
  const { menu, user, order, bundles } = cardData();
  return render(
    <SettingsContext.Provider value={{ showCredits: true, bundles }}>
      <Layout
        handleCreateOrder={handleCreateOrder}
        isEditingOrder={true}
        menu={menu}
        order={order}
        setIsEditingOrder={mock(() => {})}
        user={user}
      />
    </SettingsContext.Provider>
  );
}

test("a card order shows Edit Order", () => {
  const { menu, user, order } = cardData();
  const onEditOrder = mock(() => {});
  render(
    <Order menu={menu} user={user} order={order} onEditOrder={onEditOrder} />
  );
  expect(screen.getByRole("button", { name: "Edit Order" })).toBeTruthy();
});

test("editing a card order: no payment, and Save sends the cart", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock<SaveOrder>(() => Promise.resolve());
  renderEditing(handleCreateOrder);

  expect(screen.getByTestId("card-order-edit").textContent).toContain(
    "Card orders can be changed as long as the total doesn't go up."
  );
  expect(screen.queryByTestId("payment-element")).toBeNull();
  expect(screen.queryByLabelText("Price")).toBeNull();
  expect(screen.queryByLabelText("Email")).toBeNull();

  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Save changes" }));
  });
  await waitFor(() => expect(handleCreateOrder).toHaveBeenCalledTimes(1));
  const [body, options] = handleCreateOrder.mock.calls[0];
  expect(body.cart.map((l) => l.itemId).sort()).toEqual([1, 3]);
  expect(body).not.toHaveProperty("price");
  expect(options).toEqual({ throwErrors: true });
});

test("adding to a card order is stopped inline", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock<SaveOrder>(() => Promise.resolve());
  renderEditing(handleCreateOrder);

  await user.click(screen.getByTestId("pickup-day-3-1"));
  await user.click(screen.getByTestId("add-to-cart-3"));

  expect(screen.getByRole("alert").textContent).toContain(
    "This costs more than your order did."
  );
  const save = screen.getByRole<HTMLButtonElement>("button", {
    name: "Save changes",
  });
  expect(save.disabled).toBe(true);
  expect(handleCreateOrder).not.toHaveBeenCalled();
});

test("the server's refusal shows inline, not in an alert box", async () => {
  const user = userEvent.setup();
  const handleCreateOrder = mock<SaveOrder>(() =>
    Promise.reject(new Error("This order has already been paid for"))
  );
  renderEditing(handleCreateOrder);

  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Save changes" }));
  });
  expect((await screen.findByRole("alert")).textContent).toBe(
    "This order has already been paid for"
  );
});
