import React from "react";
import { expect, mock, test } from "bun:test";
import { act, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import "./stripeMock";
import HolidayMenuTab from "menu/HolidayMenuTab";
import { SettingsContext } from "menu/Contexts";
import { applyComp, cartPricing } from "buy/pricing";
import mockMenuJson from "./mockMenuJson";
import type {
  CompOrderRequest,
  MenuUser,
  SaveOrder,
} from "../../../app/javascript/types/api";

// A comp link (CompLink) at a bakery checkout, on the holiday menu
// (mockMenuJson's items): Baguette (id 3, $3) and Classic (id 1, $4) are
// Motzi's; the member has no credits, so only the comp and the card pay.

function renderWithComp(user: Partial<MenuUser>, fixedItemIds: number[] = []) {
  window.gon = { stripeApiKey: "no-such-key" };
  const handleCreateOrder = mock((_order: CompOrderRequest): Promise<unknown> =>
    Promise.resolve()
  );
  const {
    menu,
    user: menuUser,
    bundles,
  } = mockMenuJson({ order: false, user });
  menu.items = menu.items.map((item) =>
    fixedItemIds.includes(item.id) ? { ...item, payWhatYouCan: false } : item
  );
  render(
    <SettingsContext.Provider value={{ showCredits: true, bundles }}>
      <HolidayMenuTab
        handleCreateOrder={handleCreateOrder as SaveOrder}
        menu={menu}
        order={null}
        user={menuUser}
      />
    </SettingsContext.Provider>
  );
  return { handleCreateOrder };
}

async function add(user: ReturnType<typeof userEvent.setup>, itemId: number) {
  await user.click(screen.getByTestId(`pickup-day-${itemId}-1`));
  await user.click(screen.getByTestId(`add-to-cart-${itemId}`));
}

test("applyComp: the comp pays Motzi's items, never a fixed-price maker's item", () => {
  const { menu } = mockMenuJson({ order: false });
  const items = menu.items.map((item) =>
    item.id === 4 ? { ...item, payWhatYouCan: false } : item
  );
  const pricing = cartPricing({
    cart: [
      { itemId: 3, quantity: 2, pickupDayId: 1 }, // $6 Motzi
      { itemId: 4, quantity: 1, pickupDayId: 1 }, // $2 a maker's, fixed
    ],
    items,
    enablePayWhatYouCan: true,
  });
  expect(applyComp(pricing, 10).comp).toBe(6);
  expect(applyComp(pricing, 10).minimum).toBe(2);
  expect(applyComp(pricing, 4).comp).toBe(4);
  expect(applyComp(pricing, 4).suggestedTotal).toBe(4);
});

test("a comp that covers the cart: nothing on the card, no email, no card form", async () => {
  const user = userEvent.setup();
  const { handleCreateOrder } = renderWithComp({ credits: 0, compBalance: 10 });

  await add(user, 3);
  const comp = screen.getByTestId("comp-applied");
  expect(comp.textContent).toContain("$3.00 from your comp");
  expect(comp.textContent).toContain("$7.00 left for next time");
  expect(comp.textContent).toContain("Nothing on your card");
  expect(screen.queryByLabelText("Email")).toBeNull();
  expect(screen.queryByTestId("paying-nothing")).toBeNull();

  await act(async () => {
    await user.click(screen.getByRole("button", { name: "Submit Order" }));
  });
  await waitFor(() => expect(handleCreateOrder).toHaveBeenCalledTimes(1));
  const order = handleCreateOrder.mock.calls[0][0];
  expect(order.useComp).toBe(true);
  expect(order.compApplied).toBe(3);
  expect(order.price).toBe(0);
  expect("email" in order).toBe(false);
  expect(order.uid).toBe("fake_hashid");
});

test("a maker's fixed-price item goes on the card even with comp to spare", async () => {
  const user = userEvent.setup();
  renderWithComp({ credits: 0, compBalance: 10 }, [4]);

  await add(user, 3);
  await add(user, 4);
  const comp = screen.getByTestId("comp-applied");
  expect(comp.textContent).toContain("$3.00 from your comp");
  expect(comp.textContent).toContain("$2.00 on card");
  expect((screen.getByLabelText("Price") as HTMLInputElement).value).toBe("2");
});

test("no comp, no comp card", async () => {
  const user = userEvent.setup();
  renderWithComp({ credits: 0, compBalance: 0 });
  await add(user, 3);
  expect(screen.queryByTestId("comp-applied")).toBeNull();
  expect(screen.getByLabelText("Email")).toBeTruthy();
});
