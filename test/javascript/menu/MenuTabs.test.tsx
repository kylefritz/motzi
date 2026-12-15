import React from "react";
import { afterEach, expect, mock, test } from "bun:test";
import { act, cleanup, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import MenuTabs, {
  tabDates,
  hashOpensHoliday,
  hashOpensPizza,
  menuSlug,
} from "menu/MenuTabs";
import { SettingsContext } from "menu/Contexts";
import mockMenuJson from "./mockMenuJson";

const emptyOrder = {
  id: 999,
  comments: null,
  items: [],
  stripeReceiptUrl: null,
  stripeChargeAmount: null,
};

// the week's pizza menu (#489): Thursday & Saturday
const pizzaData = {
  menu: { name: "Pizza Mazone" },
  pickupDays: [
    { pickupAt: "2099-12-10T18:00:00-05:00" },
    { pickupAt: "2099-12-12T17:00:00-05:00" },
  ],
} as any;

function renderMenuTabs({
  holidayOrder = null,
  initialTab,
  regularMenu = true,
  holiday = true,
  pizza = false,
  guest = false,
}: {
  guest?: boolean;
  holidayOrder?: any;
  initialTab?: string;
  regularMenu?: boolean;
  holiday?: boolean;
  pizza?: boolean;
} = {}) {
  const data = mockMenuJson({ order: false });
  const holidayData = mockMenuJson({ order: false });
  holidayData.menu.name = "Passover Pre-Order";

  return render(
    <SettingsContext.Provider
      value={{ showCredits: true, bundles: data.bundles }}
    >
      <MenuTabs
        handleCreateHolidayOrder={mock(() => Promise.resolve())}
        handleCreateRegularOrder={mock(() => Promise.resolve())}
        holidayMenu={holiday ? holidayData.menu : null}
        holidayOrder={holidayOrder}
        isEditingOrder={false}
        regularMenu={regularMenu ? data.menu : null}
        regularOrder={null}
        setIsEditingOrder={mock(() => {})}
        user={guest ? null : data.user}
        initialTab={initialTab}
        pizza={
          pizza ? { data: pizzaData, panel: <p>The pizza panel</p> } : null
        }
      />
    </SettingsContext.Provider>
  );
}

const selected = (name: RegExp) =>
  screen.getByRole("tab", { name }).getAttribute("aria-selected");

afterEach(() => {
  cleanup();
  window.history.replaceState({}, "", "/menu");
});

test("hashOpensHoliday matches #holiday and words of the menu name", () => {
  const name = "Thanksgiving Pre-Order 2026";
  expect(menuSlug(name)).toBe("thanksgiving-pre-order-2026");
  expect(hashOpensHoliday("#thanksgiving", name)).toBe(true);
  expect(hashOpensHoliday("#Thanksgiving-2026", name)).toBe(true);
  expect(hashOpensHoliday("#thanksgiving%20pre-order", name)).toBe(true);
  expect(hashOpensHoliday("#holiday", name)).toBe(true);
  expect(hashOpensHoliday("#passover", name)).toBe(false);
  expect(hashOpensHoliday("#thanks", name)).toBe(false);
  expect(hashOpensHoliday("", name)).toBe(false);
  expect(hashOpensHoliday("#%E0%A4%A", name)).toBe(false);
});

test("the regular menu opens first without a hash", () => {
  renderMenuTabs();
  expect(selected(/^Holiday/)).toBe("false");
});

test("/menu#passover deep-links to the holiday menu", () => {
  window.history.replaceState({}, "", "/menu?uid=abc#passover");
  renderMenuTabs();
  expect(selected(/^Holiday/)).toBe("true");
});

test("an unrelated hash leaves the regular menu open", () => {
  window.history.replaceState({}, "", "/menu#thanksgiving");
  renderMenuTabs();
  expect(selected(/^Holiday/)).toBe("false");
});

test("switching tabs keeps the hash (and the query) in step", async () => {
  const user = userEvent.setup();
  window.history.replaceState({}, "", "/menu?uid=abc");
  renderMenuTabs();

  await user.click(screen.getByRole("tab", { name: /^Holiday/ }));
  expect(selected(/^Holiday/)).toBe("true");
  expect(location.hash).toBe("#passover-pre-order");
  expect(location.search).toBe("?uid=abc");

  await user.click(screen.getAllByRole("tab")[0]);
  expect(selected(/^Holiday/)).toBe("false");
  expect(location.hash).toBe("");
  expect(location.search).toBe("?uid=abc");
});

test("a hash change while the page is open switches tabs", () => {
  renderMenuTabs();
  act(() => {
    window.location.hash = "#holiday";
    window.dispatchEvent(new window.Event("hashchange"));
  });
  expect(selected(/^Holiday/)).toBe("true");

  act(() => {
    window.history.replaceState({}, "", "/menu");
    window.dispatchEvent(new window.Event("hashchange"));
  });
  expect(selected(/^Holiday/)).toBe("false");
});

test("holiday badge is visible before placing order", () => {
  renderMenuTabs();
  expect(screen.getByText("Holiday")).toBeTruthy();
});

test("holiday badge stays visible after placing order", () => {
  renderMenuTabs({ holidayOrder: emptyOrder });
  expect(screen.getByText("Holiday")).toBeTruthy();
});

test("?tab=email opens Email Settings even when a holiday menu is open", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ initialTab: "email" });
  expect(screen.getByText("Email Settings")).toBeTruthy();
  expect(screen.queryByRole("tablist")).toBeNull();

  // back returns to the menus
  await user.click(screen.getByText(/Back to menu/));
  expect(screen.getByRole("tablist")).toBeTruthy();
  expect(screen.queryByText("Email Settings")).toBeNull();
});

test("?tab=email wins when the holiday menu is the only menu", () => {
  renderMenuTabs({ initialTab: "email", regularMenu: false });
  expect(screen.getByText("Email Settings")).toBeTruthy();
});

test("without ?tab=email the menus show as before", () => {
  renderMenuTabs();
  expect(screen.getByRole("tablist")).toBeTruthy();
  expect(screen.queryByText("Email Settings")).toBeNull();
});

test("hashOpensPizza", () => {
  expect(hashOpensPizza("#pizza")).toBe(true);
  expect(hashOpensPizza("#Pizza")).toBe(true);
  expect(hashOpensPizza("#pizza-mazone")).toBe(false);
  expect(hashOpensPizza("")).toBe(false);
});

test("/menu#pizza opens the Pizza tab", () => {
  window.history.replaceState({}, "", "/menu?uid=abc#pizza");
  renderMenuTabs({ pizza: true });
  expect(selected(/^Pizza$/)).toBe("true");
  expect(screen.getByText("The pizza panel")).toBeTruthy();
});

test("without a pizza menu, #pizza leaves the regular menu open", () => {
  window.history.replaceState({}, "", "/menu#pizza");
  renderMenuTabs();
  expect(screen.queryByRole("tab", { name: /Pizza/ })).toBeNull();
  expect(screen.getAllByRole("tab")[0].getAttribute("aria-selected")).toBe(
    "true"
  );
});

test("three tabs: arrow keys move through them and the hash follows", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true });
  const tabs = screen.getAllByRole("tab");
  expect(tabs).toHaveLength(3);

  tabs[0].focus();
  await user.keyboard("{ArrowRight}");
  expect(selected(/^Holiday/)).toBe("true");
  await user.keyboard("{ArrowRight}");
  expect(selected(/^Pizza$/)).toBe("true");
  expect(location.hash).toBe("#pizza");
  expect(document.activeElement).toBe(
    screen.getByRole("tab", { name: /^Pizza$/ })
  );
  await user.keyboard("{ArrowRight}");
  expect(tabs[0].getAttribute("aria-selected")).toBe("true");
  expect(location.hash).toBe("");
  await user.keyboard("{ArrowLeft}");
  expect(selected(/^Pizza$/)).toBe("true");
});

test("the Bread tab's card opens the Pizza tab", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true, holiday: false });
  const card = screen.getByTestId("pizza-card");
  expect(card.textContent).toContain("Pizza Mazone is here Thu & Sat");
  expect(card.textContent).toContain("See this week's pies →");

  await user.click(card);
  expect(selected(/^Pizza$/)).toBe("true");
  expect(location.hash).toBe("#pizza");
});

test("a hash change to #pizza switches to the Pizza tab", () => {
  renderMenuTabs({ pizza: true });
  act(() => {
    window.location.hash = "#pizza";
    window.dispatchEvent(new window.Event("hashchange"));
  });
  expect(selected(/^Pizza$/)).toBe("true");
});

// "all menus should show the subscriber and credits header": once, above
// whichever tab is open, for a member (or a uid link); never for a guest.
const headers = () => screen.queryAllByRole("heading", { name: "Subscriber" });

test("a member sees the subscriber and credits header once on every tab", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true });

  for (const tab of [/^Weekly$/, /^Holiday/, /^Pizza$/]) {
    const button = screen
      .getAllByRole("tab")
      .find((t) => tab.test(t.textContent || ""))!;
    await user.click(button);
    expect(button.getAttribute("aria-selected")).toBe("true");
    expect(headers()).toHaveLength(1);
    expect(screen.getByText("Kyle Fritz")).toBeTruthy();
    expect(screen.getAllByRole("heading", { name: "Credits" })).toHaveLength(1);
    expect(screen.getByText("Not you?")).toBeTruthy();
  }
});

test("Email settings works from the Pizza tab", async () => {
  const user = userEvent.setup();
  window.history.replaceState({}, "", "/menu#pizza");
  renderMenuTabs({ pizza: true });
  expect(selected(/^Pizza$/)).toBe("true");

  await user.click(screen.getByText("Email settings"));
  expect(screen.getByText("Email Settings")).toBeTruthy();
  await user.click(screen.getByText(/Back to menu/));
  expect(headers()).toHaveLength(1);
});

test("a guest sees no subscriber header on any tab", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true, guest: true });
  for (const button of screen.getAllByRole("tab")) {
    await user.click(button);
    expect(headers()).toHaveLength(0);
  }
});

test("tabs say Weekly, Holiday with its dates, and Pizza", () => {
  renderMenuTabs({ pizza: true });
  const tabs = screen.getAllByRole("tab");
  expect(tabs[0].textContent).toBe("Weekly");
  expect(tabs[1].textContent).toMatch(/^Holiday\d/);
  expect(tabs[2].textContent).toBe("Pizza");
  // the full names are still there on hover
  expect(tabs[1].getAttribute("title")).toBe("Passover Pre-Order");
  expect(tabs[2].getAttribute("title")).toBe("Pizza Mazone");
});

test("tabDates lists every day, writing each month once", () => {
  const at = (d: string) => ({ pickupAt: `${d}T10:00:00-05:00` });
  // the real holiday menu: 4 pickups, out of order
  expect(
    tabDates([
      at("2026-12-23"),
      at("2026-12-17"),
      at("2026-12-19"),
      at("2026-12-18"),
    ])
  ).toBe("12/17, 18, 19, 23");
  // two pickups on one day show once
  expect(tabDates([at("2026-12-18"), at("2026-12-18")])).toBe("12/18");
  // across New Year
  expect(tabDates([at("2026-12-31"), at("2027-01-02"), at("2026-12-30")])).toBe(
    "12/30, 31, 1/2"
  );
});

// Every panel stays mounted (hidden when not open), so a cart in progress
// survives a look at another tab.
test("switching tabs keeps the weekly cart", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true });
  const weekly = within(document.getElementById("panel-regular")!);

  await user.click(weekly.getByTestId("pickup-day-3-1"));
  await user.click(weekly.getByTestId("add-to-cart-3"));
  expect(weekly.queryByText("No items")).toBeNull();

  await user.click(screen.getByRole("tab", { name: /^Pizza$/ }));
  expect(document.getElementById("panel-regular")!.hidden).toBe(true);
  await user.click(screen.getByRole("tab", { name: /^Holiday/ }));
  await user.click(screen.getByRole("tab", { name: /^Weekly$/ }));

  const back = document.getElementById("panel-regular")!;
  expect(back.hidden).toBe(false);
  expect(within(back).queryByText("No items")).toBeNull();
  const cartTotal = within(back)
    .getByText("Your order")
    .nextElementSibling?.querySelector(".price");
  expect(cartTotal?.textContent).toContain("1 credit");
});
