import React from "react";
import { afterEach, expect, mock, test } from "bun:test";
import { act, cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import MenuTabs, {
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
  expect(selected(/Passover/)).toBe("false");
});

test("/menu#passover deep-links to the holiday menu", () => {
  window.history.replaceState({}, "", "/menu?uid=abc#passover");
  renderMenuTabs();
  expect(selected(/Passover/)).toBe("true");
});

test("an unrelated hash leaves the regular menu open", () => {
  window.history.replaceState({}, "", "/menu#thanksgiving");
  renderMenuTabs();
  expect(selected(/Passover/)).toBe("false");
});

test("switching tabs keeps the hash (and the query) in step", async () => {
  const user = userEvent.setup();
  window.history.replaceState({}, "", "/menu?uid=abc");
  renderMenuTabs();

  await user.click(screen.getByRole("tab", { name: /Passover/ }));
  expect(selected(/Passover/)).toBe("true");
  expect(location.hash).toBe("#passover-pre-order");
  expect(location.search).toBe("?uid=abc");

  await user.click(screen.getAllByRole("tab")[0]);
  expect(selected(/Passover/)).toBe("false");
  expect(location.hash).toBe("");
  expect(location.search).toBe("?uid=abc");
});

test("a hash change while the page is open switches tabs", () => {
  renderMenuTabs();
  act(() => {
    window.location.hash = "#holiday";
    window.dispatchEvent(new window.Event("hashchange"));
  });
  expect(selected(/Passover/)).toBe("true");

  act(() => {
    window.history.replaceState({}, "", "/menu");
    window.dispatchEvent(new window.Event("hashchange"));
  });
  expect(selected(/Passover/)).toBe("false");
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
  expect(selected(/Pizza Mazone/)).toBe("true");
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
  expect(selected(/Passover/)).toBe("true");
  await user.keyboard("{ArrowRight}");
  expect(selected(/Pizza Mazone/)).toBe("true");
  expect(location.hash).toBe("#pizza");
  expect(document.activeElement).toBe(
    screen.getByRole("tab", { name: /Pizza Mazone/ })
  );
  await user.keyboard("{ArrowRight}");
  expect(tabs[0].getAttribute("aria-selected")).toBe("true");
  expect(location.hash).toBe("");
  await user.keyboard("{ArrowLeft}");
  expect(selected(/Pizza Mazone/)).toBe("true");
});

test("the Bread tab's card opens the Pizza tab", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true, holiday: false });
  const card = screen.getByTestId("pizza-card");
  expect(card.textContent).toContain("Pizza Mazone is here Thu & Sat");
  expect(card.textContent).toContain("See this week's pies →");

  await user.click(card);
  expect(selected(/Pizza Mazone/)).toBe("true");
  expect(location.hash).toBe("#pizza");
});

test("a hash change to #pizza switches to the Pizza tab", () => {
  renderMenuTabs({ pizza: true });
  act(() => {
    window.location.hash = "#pizza";
    window.dispatchEvent(new window.Event("hashchange"));
  });
  expect(selected(/Pizza Mazone/)).toBe("true");
});

// "all menus should show the subscriber and credits header": once, above
// whichever tab is open, for a member (or a uid link); never for a guest.
const headers = () => screen.queryAllByRole("heading", { name: "Subscriber" });

test("a member sees the subscriber and credits header once on every tab", async () => {
  const user = userEvent.setup();
  renderMenuTabs({ pizza: true });

  for (const tab of [/week 5/, /Passover/, /Pizza Mazone/]) {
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
  expect(selected(/Pizza Mazone/)).toBe("true");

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
