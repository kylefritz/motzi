import React from "react";
import { expect, mock, test } from "bun:test";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import Menu from "menu/Menu";
import { SettingsContext } from "menu/Contexts";
import renderMenu from "./Menu.helpers";
import { mockSubscriberMenuJson } from "./mockMenuJson";
import type { MenuOrderRequest } from "../../../app/javascript/types/api";

const getCartTotalText = () => {
  const orderHeading = screen.getByText("Your order");
  const orderContainer = orderHeading.nextElementSibling;
  const priceEl = orderContainer?.querySelector(".price");
  return priceEl ? priceEl.textContent : "";
};

test("menu for uid-user, before order", async () => {
  const user = userEvent.setup();
  const { container } = renderMenu({ order: false });

  const itemCards = container.querySelectorAll(".col-6.mb-4");
  expect(itemCards).toHaveLength(3);
  expect(screen.getByRole("button", { name: "Submit Order" })).toBeTruthy();

  // click pay it forward
  const donateBtn = screen.getByRole("button", { name: "Donate Now" });
  await user.click(donateBtn);
  await waitFor(() => expect(getCartTotalText()).toContain("1 credit"));
});

test("payItForward", () => {
  renderMenu({ payItForward: false });
  expect(screen.queryByText("Pay it forward")).toBeNull();
});

test("menu for uid-user, add item to cart", async () => {
  const user = userEvent.setup();
  const { onCreateOrder } = renderMenu({ order: false });
  expect(screen.getByText("No items")).toBeTruthy();

  screen.getByTestId("item-3");
  await user.click(screen.getByTestId("pickup-day-3-1"));
  await user.click(screen.getByTestId("add-to-cart-3"));

  await waitFor(() => expect(getCartTotalText()).toContain("1 credit"));

  await user.click(screen.getByRole("button", { name: "Submit Order" }));

  await waitFor(() => expect(onCreateOrder).toHaveBeenCalledTimes(1));

  const order = onCreateOrder.mock.calls[0][0];
  expect(order).toBeTruthy();
  const { uid, cart } = order;
  console.log("submitted card", cart);

  expect(uid).toBe("fake_hashid");
  expect(cart).toHaveLength(1);
  expect(cart[0]).toStrictEqual({
    itemId: 3,
    quantity: 1,
    pickupDayId: 1,
  });
});

test("menu for uid-user, after order", () => {
  const { container } = renderMenu();
  expect(getCartTotalText()).toContain("3 credits");
  expect(container.querySelectorAll(".col-6.mb-4")).toHaveLength(3);
  expect(screen.getByRole("button", { name: "Update Order" })).toBeTruthy();
});

test("orderCredits", async () => {
  const user = userEvent.setup();
  renderMenu({ user: { credits: 1 } }); // 3 credits in order

  expect(getCartTotalText()).toContain("3 credits");
  await user.click(screen.getByRole("button", { name: "Donate Now" }));
  await waitFor(() => expect(getCartTotalText()).toContain("4 credits")); // ok
  expect(
    screen.getByRole<HTMLButtonElement>("button", { name: "Update Order" })
      .disabled
  ).toBe(false);

  screen.getByTestId("item-3");
  await user.click(screen.getByTestId("pickup-day-3-1"));
  await user.click(screen.getByTestId("add-to-cart-3"));

  await waitFor(() => expect(getCartTotalText()).toContain("5 credits")); // too many
  const buyMore = screen.getByRole<HTMLButtonElement>("button", {
    name: "Buy more credits :)",
  });
  expect(buyMore.disabled).toBe(true);
});

test("insufficientCredits, no order", async () => {
  const user = userEvent.setup();
  renderMenu({ user: { credits: 1 }, order: false });

  await user.click(screen.getByRole("button", { name: "Donate Now" }));

  screen.getByTestId("item-3");
  await user.click(screen.getByTestId("pickup-day-3-1"));
  await user.click(screen.getByTestId("add-to-cart-3"));

  await waitFor(() => expect(getCartTotalText()).toContain("2 credits"));
  const buyMore = screen.getByRole<HTMLButtonElement>("button", {
    name: "Buy more credits :)",
  });
  expect(buyMore.disabled).toBe(true);
});

test("nag buy more credits", () => {
  const { unmount } = renderMenu({ user: { credits: 5 }, order: false });
  expect(screen.queryByText("Buy credits")).toBeNull();
  unmount();

  renderMenu({ user: { credits: 1 }, order: false });
  expect(screen.getByText("Buy credits")).toBeTruthy();
});

test("must buy more credits", () => {
  const { unmount } = renderMenu({ user: { credits: 0 }, order: false });
  expect(screen.getByText("Buy credits")).toBeTruthy();
  expect(screen.queryByRole("button", { name: "Submit Order" })).toBeNull();
  unmount();

  renderMenu({ user: { credits: 5 }, order: false });
  expect(screen.queryByText("Buy credits")).toBeNull();
  expect(screen.getByRole("button", { name: "Submit Order" })).toBeTruthy();
});

test("old menu disables submit", () => {
  const data = mockSubscriberMenuJson({ order: false });
  data.menu.isCurrent = false;

  render(
    <SettingsContext.Provider
      value={{ showCredits: true, bundles: data.bundles }}
    >
      <Menu
        {...data}
        onCreateOrder={mock((_order: MenuOrderRequest) => Promise.resolve())}
      />
    </SettingsContext.Provider>
  );

  const submitButton = screen.getByRole<HTMLButtonElement>("button", {
    name: "Old menu",
  });
  expect(submitButton.disabled).toBe(true);
});

test("editing an order with a line whose pickup day left the menu shows a note instead of crashing", async () => {
  const data = mockSubscriberMenuJson();
  const [first] = data.order!.items;
  // Baguette (item 3) was ordered for a day the bakery has since trimmed
  data.order!.items[0] = { ...first, pickupDayId: 99 };
  const onCreateOrder = mock((_order: MenuOrderRequest) => Promise.resolve());

  render(
    <SettingsContext.Provider
      value={{ showCredits: true, bundles: data.bundles }}
    >
      <Menu {...data} onCreateOrder={onCreateOrder} />
    </SettingsContext.Provider>
  );

  expect(screen.getByTestId("removed-from-order").textContent).toBe(
    "Baguette isn't available for that pickup day anymore, so we took it out of your order."
  );
  expect(getCartTotalText()).toContain("2 credits"); // Classic only

  const user = userEvent.setup();
  await user.click(screen.getByRole("button", { name: "Update Order" }));
  await waitFor(() => expect(onCreateOrder).toHaveBeenCalledTimes(1));
  expect(
    onCreateOrder.mock.calls[0][0].cart.map(({ itemId }) => itemId)
  ).toStrictEqual([1]);
});

test("emptying the cart of a placed order turns Update into Cancel Order", async () => {
  const user = userEvent.setup();
  const { onCreateOrder } = renderMenu();
  const confirm = mock(() => true);
  const realConfirm = window.confirm;
  window.confirm = confirm;
  try {
    await emptyCart(user);
    await waitFor(() => expect(screen.getByText("No items")).toBeTruthy());

    const cancel = screen.getByRole<HTMLButtonElement>("button", {
      name: "Cancel Order",
    });
    expect(cancel.disabled).toBe(false);
    await user.click(cancel);

    expect(confirm).toHaveBeenCalledTimes(1);
    await waitFor(() => expect(onCreateOrder).toHaveBeenCalledTimes(1));
    expect(onCreateOrder.mock.calls[0][0].cart).toStrictEqual([]);
  } finally {
    window.confirm = realConfirm;
  }
});

test("saying no to the cancel question keeps the order", async () => {
  const user = userEvent.setup();
  const { onCreateOrder } = renderMenu();
  const realConfirm = window.confirm;
  window.confirm = mock(() => false);
  try {
    await emptyCart(user);
    await user.click(screen.getByRole("button", { name: "Cancel Order" }));
    expect(onCreateOrder).not.toHaveBeenCalled();
  } finally {
    window.confirm = realConfirm;
  }
});

// take every line out of the order, one at a time: each removal re-renders
async function emptyCart(user: ReturnType<typeof userEvent.setup>) {
  for (let i = 0; i < 20; i++) {
    const close = screen.queryAllByRole("button", { name: "Close" });
    if (close.length === 0) return;
    await user.click(close[0]);
  }
}

// A weekly menu left blank on purpose (the holiday menu covers that week):
// members get its note and one short line, not an empty order form.
test("an empty menu: the note and a short line, no order form", () => {
  renderMenu({ order: false, items: [] });
  expect(screen.getByTestId("nothing-on-menu").textContent).toContain(
    "Nothing's on the menu right now"
  );
  expect(document.querySelector(".bakers-note")?.textContent).toContain(
    "subscribers note copy"
  );
  expect(screen.queryByText(/Nothing for that day/)).toBeNull();
  expect(screen.queryByRole("button", { name: "Submit Order" })).toBeNull();
});
