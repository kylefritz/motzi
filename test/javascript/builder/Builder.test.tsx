import React from "react";
import { beforeEach, expect, mock, test } from "bun:test";
import {
  act,
  render,
  screen,
  fireEvent,
  waitFor,
  within,
} from "@testing-library/react";
import userEvent from "@testing-library/user-event";

type Menu = typeof menuResponse;

const menuResponse = {
  id: 42,
  orderingDeadlineText: "Order by Tuesday",
  leadtimeHours: 27,
  weekId: "24w02",
  defaultPickupDate: "2024-01-11",
  addedMenuItemId: null as number | null,
  recentMenus: [],
  pickupDays: [
    {
      id: 1,
      pickupAt: "2024-01-10T10:00:00Z",
      orderDeadlineAt: "2024-01-09T10:00:00Z",
      deadlineText: "Wed 10am",
    },
    {
      id: 2,
      pickupAt: "2024-01-12T10:00:00Z",
      orderDeadlineAt: "2024-01-11T10:00:00Z",
      deadlineText: "Fri 10am",
    },
  ],
  menuItems: [
    {
      menuItemId: 10,
      itemId: 100,
      name: "Sourdough",
      description: "Tangy loaf",
      price: 5,
      credits: 1,
      image: null,
      subscriber: true,
      marketplace: true,
      payWhatYouCan: true,
      sortOrder: 1,
      limitType: "day",
      weeklyLimit: null as number | null,
      orderedCount: 0,
      pickupDays: [
        {
          id: 501,
          pickupDayId: 1,
          pickupAt: "2024-01-10T10:00:00Z",
          orderDeadlineAt: "2024-01-09T10:00:00Z",
          deadlineText: "Wed 10am",
          limit: 10 as number | null,
        },
      ],
    },
    {
      menuItemId: 11,
      itemId: 101,
      name: "Baguette",
      description: "Classic",
      price: 4,
      credits: 1,
      image: null,
      subscriber: false,
      marketplace: true,
      payWhatYouCan: true,
      sortOrder: null as number | null,
      limitType: "week",
      weeklyLimit: 20 as number | null,
      orderedCount: 12,
      pickupDays: [
        {
          id: 502,
          pickupDayId: 1,
          pickupAt: "2024-01-10T10:00:00Z",
          orderDeadlineAt: "2024-01-09T10:00:00Z",
          deadlineText: "Wed 10am",
          limit: 6 as number | null,
        },
      ],
    },
  ],
};

const itemsResponse = {
  items: [
    { id: 100, name: "Sourdough", description: "Tangy loaf", imagePath: null, price: 5, credits: 1 }, // prettier-ignore
    { id: 101, name: "Baguette", description: "Classic", imagePath: null, price: 4, credits: 1 }, // prettier-ignore
    { id: 102, name: "Ciabatta", description: "Chewy", imagePath: null, price: 5, credits: 1 }, // prettier-ignore
    { id: 103, name: "Seeded Rye", description: "Caraway", imagePath: null, price: 6, credits: 2 }, // prettier-ignore
    { id: 104, name: "Challah", description: "Braided, chewy crumb", imagePath: null, price: 5, credits: 1 }, // prettier-ignore
  ],
};

const copySourcesResponse = {
  menus: [
    { id: 41, name: "week1", weekId: "24w01", pickupDaysLabel: "Wed, Fri", itemCount: 9 }, // prettier-ignore
    { id: 40, name: "week0", weekId: "23w52", pickupDaysLabel: "Thu", itemCount: 0 }, // prettier-ignore
  ],
  suggestedId: 41,
};

// What menu_builder.json answers; a test swaps it to stand in for the server
// after a change.
let currentMenu: Menu = menuResponse;

function menuWith(change: (menu: Menu) => void): Menu {
  const copy = JSON.parse(JSON.stringify(menuResponse)) as Menu;
  change(copy);
  return copy;
}

const getMock = mock((url) => {
  if (url === "/admin/items.json") {
    return Promise.resolve({ data: itemsResponse });
  }
  if (String(url).includes("menu_builder.json")) {
    return Promise.resolve({ data: currentMenu });
  }
  if (String(url).includes("copy_sources.json")) {
    return Promise.resolve({ data: copySourcesResponse });
  }
  return Promise.reject(new Error(`Unexpected GET ${url}`));
});
const postMock = mock((..._args: unknown[]) =>
  Promise.resolve({ data: currentMenu as unknown })
);
const patchMock = mock((..._args: unknown[]) => Promise.resolve({ data: {} }));
const deleteMock = mock((..._args: unknown[]) => Promise.resolve({ data: {} }));

mock.module("axios", () => ({
  default: {
    get: getMock,
    post: postMock,
    patch: patchMock,
    delete: deleteMock,
  },
}));

// Three levels up from test/javascript/builder. The two-level path pointed at
// test/app/..., which doesn't exist, so the mock never applied.
mock.module("../../../app/javascript/lib/errorReporter", () => ({
  reportException: () => {},
  reportError: () => {},
  installGlobalErrorReporter: () => {},
}));

// jsdom has no matchMedia; stub a never-matching MediaQueryList.
function stubMediaQueryList(media: string): MediaQueryList {
  return {
    matches: false,
    media,
    onchange: null,
    addListener: () => {},
    removeListener: () => {},
    addEventListener: () => {},
    removeEventListener: () => {},
    dispatchEvent: () => false,
  };
}

// The builder asks one media question, "is this a phone?" (usePhone). A test
// answers yes with onPhone(); beforeEach puts it back to no.
function onPhone() {
  window.matchMedia = (media: string) => ({
    ...stubMediaQueryList(media),
    matches: media === "(max-width: 680px)",
  });
}

window.history.pushState({}, "", "/admin/menus/42");

const confirmSpy = mock(() => true);
const alertSpy = mock(() => {});

beforeEach(() => {
  // The axios mocks are module-level, so clear recorded calls between tests
  // to keep "not called" assertions independent of test order.
  getMock.mockClear();
  postMock.mockClear();
  patchMock.mockClear();
  deleteMock.mockClear();
  currentMenu = menuResponse;
  // The builder asks its questions in the page: no browser dialogs at all.
  confirmSpy.mockClear();
  alertSpy.mockClear();
  window.confirm = confirmSpy;
  window.alert = alertSpy;
  window.matchMedia = stubMediaQueryList;
});

async function renderBuilder() {
  const { default: MenuBuilder } = await import("builder/Builder");
  render(<MenuBuilder />);
  // Builder shows "Loading the menu…" until both GETs resolve.
  await screen.findByRole("heading", { name: "Pickup days" });
}

function menuLoads() {
  return getMock.mock.calls.filter(([url]) =>
    String(url).includes("menu_builder.json")
  ).length;
}

function pickupDayCard(label: string) {
  const list = screen.getAllByRole("list")[0];
  const card = within(list).getByText(label).closest('[role="listitem"]');
  if (!(card instanceof HTMLElement)) {
    throw new Error(`Expected pickup day card "${label}" to be present`);
  }
  return within(card);
}

// An item's row, with its More panel open (limit, pricing, remove).
async function openItem(itemId: number) {
  const row = await screen.findByTestId(`menu-item-card-${itemId}`);
  const card = within(row);
  await userEvent.click(card.getByRole("button", { name: /^More for / }));
  return card;
}

function isChecked(card: ReturnType<typeof within>, name: string) {
  return (card.getByRole("checkbox", { name }) as HTMLInputElement).checked;
}

function addBar() {
  return screen.getByRole("combobox", {
    name: "Add an item",
  }) as HTMLInputElement;
}

// What the add bar's results say, without the decorative thumbnails.
function results() {
  return within(screen.getByRole("listbox"))
    .getAllByRole("option")
    .map((el) => {
      const copy = el.cloneNode(true) as HTMLElement;
      copy.querySelectorAll("[aria-hidden]").forEach((node) => node.remove());
      return copy.textContent;
    });
}

function feedback() {
  return screen
    .getAllByRole("status")
    .find((el) => el.getAttribute("aria-label") !== "Save status")!;
}

test("shows the menu's facts, and rows instead of cards", async () => {
  await renderBuilder();

  expect(screen.getByText("2 items")).toBeTruthy();
  expect(screen.getByText("Wed 1/10 · orders close Tue 10a")).toBeTruthy();
  expect(screen.getByText("Members see: Order by Tuesday")).toBeTruthy();

  // each row edits its days and audience in place, no panel to open
  const sourdough = within(screen.getByTestId("menu-item-card-100"));
  expect(sourdough.getByText("$5.00 · 1 credit")).toBeTruthy();
  expect(isChecked(sourdough, "Subscribers")).toBe(true);
  expect(isChecked(sourdough, "Marketplace")).toBe(true);
  expect(isChecked(sourdough, "Wed")).toBe(true);
  expect(isChecked(sourdough, "Fri")).toBe(false);
  const baguette = within(screen.getByTestId("menu-item-card-101"));
  expect(isChecked(baguette, "Subscribers")).toBe(false);
  expect(isChecked(baguette, "Marketplace")).toBe(true);
  expect(baguette.getByText("12 ordered")).toBeTruthy();
  expect(sourdough.queryByText(/ordered/)).toBeNull();

  // a limit is the exception: a stamp says so when there is one, and no row
  // carries a limit box
  expect(sourdough.getByText("Limit 10")).toBeTruthy();
  expect(baguette.getByText("Limit 20 a week")).toBeTruthy();
  expect(screen.queryByLabelText(/limit/)).toBeNull();

  // the rare settings wait under More
  expect(
    sourdough.queryByRole("checkbox", { name: "Pay what you can" })
  ).toBeNull();
});

test("an item with no limit and a suggested price has nothing extra on its row", async () => {
  currentMenu = menuWith((menu) => {
    menu.menuItems[0].pickupDays[0].limit = null;
    menu.menuItems[1].payWhatYouCan = false;
    menu.menuItems[1].weeklyLimit = 0;
  });
  await renderBuilder();

  const sourdough = within(screen.getByTestId("menu-item-card-100"));
  expect(sourdough.queryByText(/limit/i)).toBeNull();
  expect(sourdough.queryByText("Fixed price")).toBeNull();

  const baguette = within(screen.getByTestId("menu-item-card-101"));
  expect(baguette.getByText("Sold out")).toBeTruthy();
  expect(baguette.getByText("Fixed price")).toBeTruthy();
});

test("Add a limit shows the limit boxes; Remove the limit clears them", async () => {
  const user = userEvent.setup();
  currentMenu = menuWith((menu) => {
    menu.menuItems[0].pickupDays[0].limit = null;
  });
  await renderBuilder();
  const card = await openItem(100);

  // no limit: one line and a way to add one, no boxes
  expect(card.getByText("No limit")).toBeTruthy();
  expect(card.queryByLabelText("Wed limit")).toBeNull();

  await user.click(card.getByRole("button", { name: "Add a limit" }));
  // one box per day the item is on (not Fri), ready to type in
  const limitInput = card.getByLabelText("Wed limit") as HTMLInputElement;
  expect(card.queryByLabelText("Fri limit")).toBeNull();
  expect(document.activeElement).toBe(limitInput);
  expect(patchMock).not.toHaveBeenCalled();

  await user.type(limitInput, "8{Enter}");
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith(
      "/admin/menu_item_pickup_days/501.json",
      { limit: 8 }
    )
  );
  expect(card.getByText("Limit 8")).toBeTruthy();

  await user.click(card.getByRole("button", { name: "Remove the limit" }));
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith(
      "/admin/menu_item_pickup_days/501.json",
      { limit: null }
    )
  );
  expect(card.getByText("No limit")).toBeTruthy();
  expect(card.queryByText("Limit 8")).toBeNull();
  expect(card.queryByLabelText("Wed limit")).toBeNull();
});

test("changing your mind about a limit saves nothing", async () => {
  const user = userEvent.setup();
  currentMenu = menuWith((menu) => {
    menu.menuItems[0].pickupDays[0].limit = null;
  });
  await renderBuilder();
  const card = await openItem(100);

  await user.click(card.getByRole("button", { name: "Add a limit" }));
  await user.click(card.getByRole("button", { name: "No limit after all" }));
  expect(card.getByText("No limit")).toBeTruthy();
  expect(patchMock).not.toHaveBeenCalled();
});

test("edits menu items", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);

  // Toggle marketplace on an item row: saved at once, shown at once.
  await user.click(card.getByRole("checkbox", { name: "Marketplace" }));
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/10.json", {
    marketplace: false,
  });
  expect(isChecked(card, "Marketplace")).toBe(false);

  // Turn off pay what you can: the price becomes a fixed minimum.
  expect(card.getByText(/\$5.00 is the suggested price/)).toBeTruthy();
  await user.click(card.getByRole("checkbox", { name: "Pay what you can" }));
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/10.json", {
    payWhatYouCan: false,
  });
  expect(card.getByText(/\$5.00 is the minimum at checkout/)).toBeTruthy();

  // Update per-pickup-day limit: no Save button, it saves when you leave it.
  const limitInput = card.getByLabelText("Wed limit") as HTMLInputElement;
  expect(limitInput.value).toBe("10");
  await user.clear(limitInput);
  await user.type(limitInput, "12");
  expect(card.queryByRole("button", { name: "Save" })).toBeNull();
  await user.tab();
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith(
      "/admin/menu_item_pickup_days/501.json",
      { limit: 12 }
    )
  );

  // Take the item off a pickup day, and put it on another.
  await user.click(card.getByRole("checkbox", { name: "Wed" }));
  expect(postMock).toHaveBeenCalledWith(
    "/admin/menus/42/remove_menu_item_pickup_day.json",
    { menuItemId: 10, pickupDayId: 1 }
  );
  await user.click(card.getByRole("checkbox", { name: "Fri" }));
  expect(postMock).toHaveBeenCalledWith("/admin/menu_item_pickup_days.json", {
    menuItemId: 10,
    pickupDayId: 2,
  });

  // Remove an item from the menu.
  await user.click(card.getByTitle("remove from menu"));
  await waitFor(() =>
    expect(postMock).toHaveBeenCalledWith(
      "/admin/menus/42/remove_menu_item.json",
      { itemId: 100 }
    )
  );
  expect(confirmSpy).not.toHaveBeenCalled();
});

test("a number field saves once on blur, not once per keystroke", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);

  const limitInput = card.getByLabelText("Wed limit");
  await user.clear(limitInput);
  await user.type(limitInput, "125");
  expect(patchMock).not.toHaveBeenCalled();
  await user.tab();

  await waitFor(() => expect(patchMock).toHaveBeenCalledTimes(1));
  expect(patchMock).toHaveBeenCalledWith(
    "/admin/menu_item_pickup_days/501.json",
    { limit: 125 }
  );
  // and the menu isn't fetched again for it
  expect(menuLoads()).toBe(1);
  expect(await screen.findByText("Saved")).toBeTruthy();
});

test("a number field saves on Enter, a pause in typing, and reverts on Escape", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);
  const limitInput = card.getByLabelText("Wed limit") as HTMLInputElement;

  await user.clear(limitInput);
  await user.type(limitInput, "7{Enter}");
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith(
      "/admin/menu_item_pickup_days/501.json",
      { limit: 7 }
    )
  );

  // Escape puts back the saved value and saves nothing
  patchMock.mockClear();
  await user.type(limitInput, "99{Escape}");
  expect(limitInput.value).toBe("7");
  await user.tab();
  expect(patchMock).not.toHaveBeenCalled();

  // left alone for a moment, it saves itself (600ms after the last key)
  await user.click(limitInput);
  await user.type(limitInput, "3");
  expect(patchMock).not.toHaveBeenCalled();
  await waitFor(
    () =>
      expect(patchMock).toHaveBeenCalledWith(
        "/admin/menu_item_pickup_days/501.json",
        { limit: 73 }
      ),
    { timeout: 2000 }
  );
  await user.tab();
  expect(patchMock).toHaveBeenCalledTimes(1);
});

test("a limit of 0 shows as 0 (sold out), blank is no limit", async () => {
  const user = userEvent.setup();
  currentMenu = menuWith((menu) => {
    menu.menuItems[0].pickupDays[0].limit = 0;
  });
  await renderBuilder();
  const card = await openItem(100);

  const limitInput = card.getByLabelText("Wed limit") as HTMLInputElement;
  expect(limitInput.value).toBe("0");

  await user.clear(limitInput);
  await user.tab();
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith(
      "/admin/menu_item_pickup_days/501.json",
      { limit: null }
    )
  );

  await user.type(limitInput, "0");
  await user.tab();
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith(
      "/admin/menu_item_pickup_days/501.json",
      { limit: 0 }
    )
  );
});

test("switches an item's limit from per day to per week", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);

  expect(card.getByLabelText("Wed limit")).toBeTruthy();
  expect(card.queryByLabelText("limit per week")).toBeNull();

  await user.click(
    card.getByRole("button", { name: "One limit for the whole week" })
  );
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/10.json", {
    limitType: "week",
  });
  // shown at once: the weekly field replaces the per-day ones, and stays
  // open though the week has no limit yet
  expect(card.getByLabelText("limit per week")).toBeTruthy();
  expect(card.queryByLabelText("Wed limit")).toBeNull();

  await user.click(card.getByRole("button", { name: "A limit for each day" }));
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/10.json", {
    limitType: "day",
  });
  expect(card.getByLabelText("Wed limit")).toBeTruthy();
});

test("a per-week item edits one weekly limit and hides the per-day ones", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(101);

  expect(card.queryByLabelText("Wed limit")).toBeNull();

  const weekly = card.getByLabelText("limit per week") as HTMLInputElement;
  expect(weekly.value).toBe("20");
  await user.clear(weekly);
  await user.type(weekly, "15");
  await user.tab();
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/11.json", {
      weeklyLimit: 15,
    })
  );

  await user.clear(weekly);
  await user.tab();
  await waitFor(() =>
    expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/11.json", {
      weeklyLimit: null,
    })
  );
});

test("removing an item that has orders asks first, in the page", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(101);

  await user.click(card.getByRole("button", { name: "Remove from menu" }));
  expect(card.getByText("12 already ordered. Remove anyway?")).toBeTruthy();
  expect(postMock).not.toHaveBeenCalled();

  await user.click(card.getByRole("button", { name: "Keep" }));
  expect(card.queryByText(/already ordered/)).toBeNull();
  expect(postMock).not.toHaveBeenCalled();

  await user.click(card.getByRole("button", { name: "Remove from menu" }));
  await user.click(card.getByRole("button", { name: "Remove" }));
  await waitFor(() =>
    expect(postMock).toHaveBeenCalledWith(
      "/admin/menus/42/remove_menu_item.json",
      { itemId: 101 }
    )
  );
  expect(confirmSpy).not.toHaveBeenCalled();
});

test("Undo puts a removed item back as it was", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);

  currentMenu = menuWith((menu) => {
    menu.menuItems.shift();
  });
  await user.click(card.getByRole("button", { name: "Remove from menu" }));
  expect(within(feedback()).getByText("Removed Sourdough.")).toBeTruthy();
  await waitFor(() =>
    expect(screen.queryByTestId("menu-item-card-100")).toBeNull()
  );

  currentMenu = menuResponse;
  await user.click(within(feedback()).getByRole("button", { name: "Undo" }));
  await waitFor(() =>
    expect(postMock).toHaveBeenCalledWith("/admin/menus/42/menu_item.json", {
      itemId: 100,
      subscriber: true,
      marketplace: true,
      payWhatYouCan: true,
      pickupDayIds: [1],
      limits: { "1": 10 },
      limitType: "day",
      sortOrder: 1,
      menuId: "42",
    })
  );
  expect(await screen.findByTestId("menu-item-card-100")).toBeTruthy();
  expect(
    await within(feedback()).findByText("Put Sourdough back.")
  ).toBeTruthy();
});

test("a failed save rolls back and says so", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);

  patchMock.mockImplementationOnce(() =>
    Promise.reject({ response: { status: 500 } })
  );
  await user.click(card.getByRole("checkbox", { name: "Marketplace" }));

  expect(
    await screen.findByText("Couldn't save that. Reloaded the menu.")
  ).toBeTruthy();
  // reloaded from the server: the toggle is back on
  await waitFor(() => expect(menuLoads()).toBe(2));
  await waitFor(() =>
    expect(
      (card.getByRole("checkbox", { name: "Marketplace" }) as HTMLInputElement)
        .checked
    ).toBeTrue()
  );
  expect(screen.queryByText("Saved")).toBeNull();
});

test("changes go to the server one at a time, in order", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const card = await openItem(100);

  // hold the first save open
  let release: (value: { data: object }) => void = () => {};
  patchMock.mockImplementationOnce(
    () => new Promise((resolve) => (release = resolve))
  );
  await user.click(card.getByRole("checkbox", { name: "Marketplace" }));
  await user.click(card.getByRole("checkbox", { name: "Subscribers" }));

  // both show at once, but only the first request is out
  expect(card.getByText(/Hidden from everyone/)).toBeTruthy();
  expect(screen.getByText("Saving…")).toBeTruthy();
  expect(patchMock).toHaveBeenCalledTimes(1);

  await act(async () => release({ data: {} }));
  await waitFor(() => expect(patchMock).toHaveBeenCalledTimes(2));
  expect(patchMock.mock.calls.map(([, body]) => body)).toEqual([
    { marketplace: false },
    { subscriber: false },
  ]);
  expect(await screen.findByText("Saved")).toBeTruthy();
  expect(menuLoads()).toBe(1);
});

test("Move up and Move down save the new order", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const rows = () =>
    screen.getAllByTestId(/menu-item-card-/).map((el) => el.dataset.testid);
  expect(rows()).toEqual(["menu-item-card-100", "menu-item-card-101"]);
  expect(
    (
      screen.getByRole("button", {
        name: "Move Sourdough up",
      }) as HTMLButtonElement
    ).disabled
  ).toBeTrue();

  // Baguette has no sort order yet, so the first move numbers the menu 1..n
  await user.click(screen.getByRole("button", { name: "Move Baguette up" }));
  expect(rows()).toEqual(["menu-item-card-101", "menu-item-card-100"]);
  await waitFor(() => expect(patchMock).toHaveBeenCalledTimes(2));
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/11.json", {
    sortOrder: 1,
  });
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/10.json", {
    sortOrder: 2,
  });

  // a numbered menu swaps the two numbers
  patchMock.mockClear();
  await user.click(screen.getByRole("button", { name: "Move Baguette down" }));
  expect(rows()).toEqual(["menu-item-card-100", "menu-item-card-101"]);
  await waitFor(() => expect(patchMock).toHaveBeenCalledTimes(2));
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/11.json", {
    sortOrder: 2,
  });
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/10.json", {
    sortOrder: 1,
  });
});

test("on a phone a row is a summary to read, and a tap opens its switches", async () => {
  const user = userEvent.setup();
  onPhone();
  await renderBuilder();
  const row = screen.getByTestId("menu-item-card-101");
  const card = within(row);

  // nothing to change by accident while scrolling: no switches, no arrows
  screen
    .getAllByTestId(/menu-item-card-/)
    .forEach((el) =>
      expect(within(el).queryAllByRole("checkbox")).toHaveLength(0)
    );
  expect(screen.queryByRole("button", { name: /^Move / })).toBeNull();
  // the row says it all in words: days, audience, exceptions, orders
  const summary = card.getByRole("button", { expanded: false });
  expect(summary.textContent).toContain("Baguette");
  expect(summary.textContent).toContain("Wed only.");
  expect(summary.textContent).toContain("Marketplace only");
  expect(summary.textContent).toContain("Limit 20 a week");
  expect(summary.textContent).toContain("12 ordered");
  expect(summary.textContent).toContain("Edit");

  await user.click(summary);
  expect(card.getByRole("button", { expanded: true })).toBeTruthy();
  expect(isChecked(card, "Wed")).toBe(true);
  expect(isChecked(card, "Fri")).toBe(false);
  expect(isChecked(card, "Subscribers")).toBe(false);

  await user.click(card.getByRole("checkbox", { name: "Fri" }));
  expect(postMock).toHaveBeenCalledWith("/admin/menu_item_pickup_days.json", {
    menuItemId: 11,
    pickupDayId: 2,
  });
  await user.click(card.getByRole("checkbox", { name: "Subscribers" }));
  expect(patchMock).toHaveBeenCalledWith("/admin/menu_items/11.json", {
    subscriber: true,
  });
  await waitFor(() => expect(summary.textContent).toContain("Everyone"));

  // reordering is in the panel, in words
  const up = card.getByRole("button", { name: "Move Baguette up" });
  expect(up.textContent).toBe("Move up");
  expect(
    (
      card.getByRole("button", {
        name: "Move Baguette down",
      }) as HTMLButtonElement
    ).disabled
  ).toBeTrue();
  patchMock.mockClear();
  await user.click(up);
  await waitFor(() => expect(patchMock).toHaveBeenCalledTimes(2));
  // it moved, and is still open
  expect(
    screen.getAllByTestId(/menu-item-card-/).map((el) => el.dataset.testid)
  ).toEqual(["menu-item-card-101", "menu-item-card-100"]);
  expect(card.getByRole("button", { expanded: true })).toBeTruthy();
});

test("on a phone an item on no pickup day, or hidden from everyone, says so", async () => {
  onPhone();
  currentMenu = menuWith((menu) => {
    menu.menuItems[0].pickupDays = [];
    menu.menuItems[1].marketplace = false;
  });
  await renderBuilder();

  expect(
    within(screen.getByTestId("menu-item-card-100")).getByText("No pickup days")
  ).toBeTruthy();
  expect(
    within(screen.getByTestId("menu-item-card-101")).getByText(
      "Hidden from everyone"
    )
  ).toBeTruthy();
});

test("one line of filters narrows the single list", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const filters = within(screen.getByRole("group", { name: "Show" }));

  await user.click(filters.getByRole("radio", { name: "Subscribers" }));
  expect(screen.getByTestId("menu-item-card-100")).toBeTruthy();
  expect(screen.queryByTestId("menu-item-card-101")).toBeNull();
  expect(screen.getByText("1 of 2 items")).toBeTruthy();
  // the order can't change while some items are hidden
  expect(
    (
      screen.getByRole("button", {
        name: "Move Sourdough down",
      }) as HTMLButtonElement
    ).disabled
  ).toBeTrue();

  await user.click(filters.getByRole("radio", { name: "Fri" }));
  expect(screen.queryByTestId(/menu-item-card-/)).toBeNull();
  expect(screen.getByText("0 of 2 items")).toBeTruthy();

  await user.click(filters.getByRole("radio", { name: "All" }));
  expect(screen.getAllByTestId(/menu-item-card-/)).toHaveLength(2);
});

test("clears all items after asking in the page", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  await user.click(screen.getByRole("button", { name: /Clear all/i }));
  expect(screen.getByText("Remove all 2 items?")).toBeTruthy();
  expect(postMock).not.toHaveBeenCalled();

  currentMenu = menuWith((menu) => {
    menu.menuItems = [];
  });
  await user.click(screen.getByRole("button", { name: "Remove all" }));
  await waitFor(() =>
    expect(postMock).toHaveBeenCalledWith(
      "/admin/menus/42/remove_menu_items.json"
    )
  );
  expect(confirmSpy).not.toHaveBeenCalled();
  expect(await screen.findByText("0 items")).toBeTruthy();
});

test("adds a pickup day in kitchen terms: two days after the last, same times", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  await user.click(screen.getByRole("button", { name: "Add a pickup day" }));
  const form = within(screen.getByRole("form", { name: "Add a pickup day" }));
  // the last day is Fri Jan 12 at 10:00, closing the day before at 10:00
  expect((form.getByLabelText("Date") as HTMLInputElement).value).toBe(
    "2024-01-14"
  );
  expect((form.getByLabelText("Pickup at") as HTMLInputElement).value).toBe(
    "10:00"
  );
  expect((form.getByLabelText("Orders close") as HTMLInputElement).value).toBe(
    "10:00"
  );
  expect((form.getByLabelText("On") as HTMLSelectElement).value).toBe("1");
  expect(
    form.getByText(
      "Pickup Sun, Jan 14 at 10a · orders close Sat, Jan 13 at 10a"
    )
  ).toBeTruthy();

  fireEvent.change(form.getByLabelText("Date"), {
    target: { value: "2024-02-01" },
  });
  await user.click(form.getByRole("button", { name: "Add pickup day" }));

  expect(postMock).toHaveBeenCalledWith("/admin/pickup_days.json", {
    pickupAt: "2024-02-01T10:00",
    orderDeadlineAt: "2024-01-31T10:00",
    menuId: "42",
  });
  expect(alertSpy).not.toHaveBeenCalled();
});

test('"Day before at 9pm" sends the right deadline', async () => {
  const user = userEvent.setup();
  await renderBuilder();

  await user.click(screen.getByRole("button", { name: "Add a pickup day" }));
  const form = within(screen.getByRole("form", { name: "Add a pickup day" }));
  // The first of the month, so "the day before" crosses into the month before.
  fireEvent.change(form.getByLabelText("Date"), {
    target: { value: "2024-03-01" },
  });
  fireEvent.change(form.getByLabelText("Pickup at"), {
    target: { value: "12:00" },
  });
  fireEvent.change(form.getByLabelText("Orders close"), {
    target: { value: "21:00" },
  });
  await user.selectOptions(form.getByLabelText("On"), "Day before");
  await user.click(form.getByRole("button", { name: "Add pickup day" }));

  expect(postMock).toHaveBeenCalledWith("/admin/pickup_days.json", {
    pickupAt: "2024-03-01T12:00",
    orderDeadlineAt: "2024-02-29T21:00",
    menuId: "42",
  });
});

test("the pickup day form says what's wrong in place", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  await user.click(screen.getByRole("button", { name: "Add a pickup day" }));
  const form = within(screen.getByRole("form", { name: "Add a pickup day" }));

  fireEvent.change(form.getByLabelText("Date"), { target: { value: "" } });
  await user.click(form.getByRole("button", { name: "Add pickup day" }));
  expect(form.getByText("Pick a date.")).toBeTruthy();

  // closing after pickup starts makes no sense
  fireEvent.change(form.getByLabelText("Date"), {
    target: { value: "2024-02-01" },
  });
  await user.selectOptions(form.getByLabelText("On"), "Same day");
  fireEvent.change(form.getByLabelText("Orders close"), {
    target: { value: "11:00" },
  });
  await user.click(form.getByRole("button", { name: "Add pickup day" }));
  expect(form.getByText("Orders need to close before pickup.")).toBeTruthy();

  expect(postMock).not.toHaveBeenCalled();
  expect(alertSpy).not.toHaveBeenCalled();
});

test("removes a pickup day only after confirming", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  const card = pickupDayCard("Wed, Jan 10 at 10a");
  await user.click(card.getByRole("button", { name: "Remove" }));
  expect(card.getByText("Remove Wed, Jan 10 at 10a?")).toBeTruthy();
  await user.click(card.getByRole("button", { name: "Keep" }));
  expect(deleteMock).not.toHaveBeenCalled();

  await user.click(card.getByRole("button", { name: "Remove" }));
  await user.click(
    within(card.getByRole("group")).getByRole("button", { name: "Remove" })
  );
  await waitFor(() =>
    expect(deleteMock).toHaveBeenCalledWith("/admin/pickup_days/1.json")
  );
  expect(confirmSpy).not.toHaveBeenCalled();
});

test("shows the server's reason when a pickup day can't be deleted", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  const reason =
    "Can't delete Wednesday 01/10/24: 3 order items are for this pickup day. Move or remove those orders first.";
  deleteMock.mockImplementationOnce(() =>
    Promise.reject({ response: { status: 422, data: { error: reason } } })
  );

  const card = pickupDayCard("Wed, Jan 10 at 10a");
  await user.click(card.getByRole("button", { name: "Remove" }));
  await user.click(
    within(card.getByRole("group")).getByRole("button", { name: "Remove" })
  );

  // in the row, not a browser alert
  expect(await card.findByText(reason)).toBeTruthy();
  expect(alertSpy).not.toHaveBeenCalled();
  // Still listed: nothing was deleted.
  expect(pickupDayCard("Wed, Jan 10 at 10a")).toBeTruthy();
  // and no "couldn't save" banner: the row already says why
  expect(screen.queryByText(/Couldn't save that/)).toBeNull();
});

test("edits an existing pickup day", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  const card = pickupDayCard("Wed, Jan 10 at 10a");
  await user.click(card.getByRole("button", { name: "Edit" }));

  // the saved day, in the form's terms
  expect((card.getByLabelText("Date") as HTMLInputElement).value).toBe(
    "2024-01-10"
  );
  expect((card.getByLabelText("On") as HTMLSelectElement).value).toBe("1");

  fireEvent.change(await card.findByLabelText("Date"), {
    target: { value: "2024-01-15" },
  });
  fireEvent.change(card.getByLabelText("Pickup at"), {
    target: { value: "09:00" },
  });
  fireEvent.change(card.getByLabelText("Orders close"), {
    target: { value: "09:00" },
  });
  await user.click(card.getByRole("button", { name: "Save" }));

  expect(patchMock).toHaveBeenCalledWith("/admin/pickup_days/1.json", {
    pickupAt: "2024-01-15T09:00",
    orderDeadlineAt: "2024-01-14T09:00",
  });
  // Saving closes the editor once the PATCH resolves.
  expect(await card.findByRole("button", { name: "Edit" })).toBeTruthy();
});

test("a deadline that isn't 0 to 3 days before keeps its own date", async () => {
  const user = userEvent.setup();
  currentMenu = menuWith((menu) => {
    // orders close a week ahead (a holiday pre-order)
    menu.pickupDays[0].orderDeadlineAt = "2024-01-03T21:00:00Z";
  });
  await renderBuilder();

  const card = pickupDayCard("Wed, Jan 10 at 10a");
  await user.click(card.getByRole("button", { name: "Edit" }));
  expect((card.getByLabelText("On") as HTMLSelectElement).value).toBe("date");
  expect((card.getByLabelText("Close date") as HTMLInputElement).value).toBe(
    "2024-01-03"
  );

  // changing only the pickup time leaves the deadline where it was
  fireEvent.change(card.getByLabelText("Pickup at"), {
    target: { value: "11:00" },
  });
  await user.click(card.getByRole("button", { name: "Save" }));
  expect(patchMock).toHaveBeenCalledWith("/admin/pickup_days/1.json", {
    pickupAt: "2024-01-10T11:00",
    orderDeadlineAt: "2024-01-03T21:00",
  });
});

test("opens the pickup day editor right after a menu reload", async () => {
  const user = userEvent.setup();
  // Regression for #376: a mount-time reset effect in EditablePickupDay could
  // flush after this Edit click (the reload renders outside act) and close the
  // editor again. It only lost the race occasionally, so this is a tripwire.
  await renderBuilder();

  const card = pickupDayCard("Wed, Jan 10 at 10a");
  await user.click(card.getByRole("button", { name: "Remove" }));
  await user.click(
    within(card.getByRole("group")).getByRole("button", { name: "Remove" })
  );
  expect(deleteMock).toHaveBeenCalledWith("/admin/pickup_days/1.json");

  await user.click(card.getByRole("button", { name: "Edit" }));
  expect(await card.findByLabelText("Pickup at")).toBeTruthy();
});

test("adds a menu item by typing its name and pressing Enter", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  const input = addBar();
  currentMenu = menuWith((menu) => {
    menu.addedMenuItemId = 12;
    menu.menuItems.push({
      ...menu.menuItems[0],
      menuItemId: 12,
      itemId: 102,
      name: "Ciabatta",
      sortOrder: 2,
    });
  });
  await user.type(input, "ciab{Enter}");

  expect(postMock).toHaveBeenCalledWith("/admin/menus/42/menu_item.json", {
    itemId: 102,
    subscriber: true,
    marketplace: true,
    payWhatYouCan: true,
    pickupDayIds: [1, 2],
    menuId: "42",
  });
  // ready for the next one: cleared, still focused
  expect(input.value).toBe("");
  expect(document.activeElement).toBe(input);

  // the new row is there (from the POST's answer, with no reload) and it says so
  expect(await screen.findByTestId("menu-item-card-102")).toBeTruthy();
  expect(within(feedback()).getByText("Added Ciabatta.")).toBeTruthy();
  expect(menuLoads()).toBe(1);

  // Undo takes it back off
  postMock.mockClear();
  await user.click(within(feedback()).getByRole("button", { name: "Undo" }));
  await waitFor(() =>
    expect(postMock).toHaveBeenCalledWith(
      "/admin/menus/42/remove_menu_item.json",
      { itemId: 102 }
    )
  );
});

test("search matches names first, then descriptions, and leaves out what's on the menu", async () => {
  const user = userEvent.setup();
  await renderBuilder();
  const input = addBar();

  // nothing typed: every item not on the menu (by id), A to Z, then "create"
  await user.click(input);
  expect(input.getAttribute("aria-expanded")).toBe("true");
  expect(results()).toEqual([
    "Challah$5.00 · 1 credit",
    "Ciabatta$5.00 · 1 credit",
    "Seeded Rye$6.00 · 2 credits",
    "+ Create a new item",
  ]);

  // "chewy" is in two descriptions; "ch" is in a name, which goes first
  await user.type(input, "CH");
  expect(results()).toEqual([
    "Challah$5.00 · 1 credit",
    "Ciabatta$5.00 · 1 credit",
    "+ Create “CH” as a new item",
  ]);

  // an item on the menu can't be found, whatever it's called
  await user.clear(input);
  await user.type(input, "sourdough");
  expect(results()).toEqual(["+ Create “sourdough” as a new item"]);

  // arrows move, Escape closes
  await user.clear(input);
  await user.type(input, "e");
  const activeOption = () =>
    within(screen.getByRole("listbox"))
      .getAllByRole("option")
      .find((el) => el.getAttribute("aria-selected") === "true");
  // the first match is ready for Enter
  expect(activeOption()?.textContent).toContain("Seeded Rye");
  await user.keyboard("{ArrowDown}");
  expect(activeOption()?.textContent).toContain("Challah");
  expect(input.getAttribute("aria-activedescendant")).toBe(
    activeOption()?.id ?? ""
  );
  await user.keyboard("{Escape}");
  expect(screen.queryByRole("listbox")).toBeNull();
  expect(input.getAttribute("aria-expanded")).toBe("false");
  expect(postMock).not.toHaveBeenCalled();
});

test("matching is by id: a second item with the same name can still be added", async () => {
  const user = userEvent.setup();
  itemsResponse.items.push({ id: 105, name: "Sourdough", description: "the other one", imagePath: null, price: 9, credits: 1 }); // prettier-ignore
  try {
    await renderBuilder();
    await user.type(addBar(), "sourd");
    expect(results()).toEqual([
      "Sourdough$9.00 · 1 credit",
      "+ Create “sourd” as a new item",
    ]);
  } finally {
    itemsResponse.items.pop();
  }
});

test("a pickup day added after the page loaded is on the next item added", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  // the menu gains a third day (as after "Add pickup day" and its reload)
  currentMenu = menuWith((menu) => {
    menu.pickupDays.push({
      id: 3,
      pickupAt: "2024-01-13T10:00:00Z",
      orderDeadlineAt: "2024-01-12T10:00:00Z",
      deadlineText: "Sat 10am",
    });
  });
  await user.click(screen.getByRole("button", { name: "Add a pickup day" }));
  await user.click(
    within(screen.getByRole("form", { name: "Add a pickup day" })).getByRole(
      "button",
      { name: "Add pickup day" }
    )
  );
  await screen.findByText("Sat, Jan 13 at 10a");

  await user.type(addBar(), "rye{Enter}");
  expect(postMock).toHaveBeenCalledWith(
    "/admin/menus/42/menu_item.json",
    expect.objectContaining({ itemId: 103, pickupDayIds: [1, 2, 3] })
  );
});

test("Options set the audience and days for the next items added", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  await user.click(screen.getByRole("button", { name: "Options" }));
  const options = within(
    screen.getByRole("group", { name: "Options for items you add" })
  );
  await user.click(options.getByRole("checkbox", { name: "Subscribers" }));
  await user.click(options.getByRole("checkbox", { name: "Pay what you can" }));
  await user.click(options.getByRole("checkbox", { name: "Wed" }));
  await user.click(screen.getByRole("button", { name: "Options" }));
  expect(
    screen.getByText("Adding to: Fri only · Marketplace only · fixed price")
  ).toBeTruthy();

  await user.type(addBar(), "chal{Enter}");
  expect(postMock).toHaveBeenCalledWith("/admin/menus/42/menu_item.json", {
    itemId: 104,
    subscriber: false,
    marketplace: true,
    payWhatYouCan: false,
    pickupDayIds: [2],
    menuId: "42",
  });
});

test("says so when the server refuses an add", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  postMock.mockImplementationOnce(() =>
    Promise.reject({
      response: {
        status: 422,
        data: { error: "Ciabatta is already on this menu." },
      },
    })
  );
  await user.type(addBar(), "ciab{Enter}");

  expect(
    await within(feedback()).findByText("Ciabatta is already on this menu.")
  ).toBeTruthy();
  expect(screen.queryByText(/Couldn't save that/)).toBeNull();
  // nothing was saved, so the marker doesn't say it was
  expect(screen.queryByText("Saved")).toBeNull();
});

test("creates a new item right in the builder", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  const input = addBar();
  // nothing matches, so Enter lands on "create"
  await user.type(input, "Olive Loaf{Enter}");
  const form = within(screen.getByRole("form", { name: "Create a new item" }));
  expect((form.getByLabelText("Name") as HTMLInputElement).value).toBe(
    "Olive Loaf"
  );
  // defaults: 1 credit, and the price most items have
  expect((form.getByLabelText("Credits") as HTMLInputElement).value).toBe("1");
  expect((form.getByLabelText("Price ($)") as HTMLInputElement).value).toBe(
    "5"
  );

  await user.type(form.getByLabelText("Description"), "Castelvetrano olives");
  await user.clear(form.getByLabelText("Price ($)"));
  await user.type(form.getByLabelText("Price ($)"), "7.50");
  const photo = new File(["jpeg bytes"], "loaf.jpg", { type: "image/jpeg" });
  await user.upload(form.getByLabelText("Photo"), photo);

  // the server says the name is taken: shown beside the field
  postMock.mockImplementationOnce(() =>
    Promise.reject({
      response: {
        status: 422,
        data: {
          error:
            "There's already an item called Olive Loaf. Add that one instead.",
          errors: {
            name: "There's already an item called Olive Loaf. Add that one instead.",
          },
        },
      },
    })
  );
  await user.click(form.getByRole("button", { name: "Create and add" }));
  expect(
    await form.findByText(
      "There's already an item called Olive Loaf. Add that one instead."
    )
  ).toBeTruthy();
  expect(form.getByLabelText("Name").getAttribute("aria-invalid")).toBe("true");

  // rename it and send again
  currentMenu = menuWith((menu) => {
    menu.addedMenuItemId = 13;
    menu.menuItems.push({
      ...menu.menuItems[0],
      menuItemId: 13,
      itemId: 200,
      name: "Olive Sourdough",
      price: 7.5,
      sortOrder: 2,
    });
  });
  postMock.mockClear();
  await user.type(
    form.getByLabelText("Name"),
    "{Control>}a{/Control}Olive Sourdough"
  );
  await user.click(
    form.getByRole("button", { name: /Create and add|Creating/ })
  );

  await waitFor(() => expect(postMock).toHaveBeenCalledTimes(1));
  const [url, body] = postMock.mock.calls[0] as [string, FormData];
  expect(url).toBe("/admin/menus/42/create_item.json");
  expect(body).toBeInstanceOf(FormData);
  expect(Object.fromEntries([...body.entries()].filter(([key]) => key !== "image" && key !== "pickup_day_ids[]"))).toEqual({
    name: "Olive Sourdough",
    description: "Castelvetrano olives",
    price: "7.50",
    credits: "1",
    subscriber: "true",
    marketplace: "true",
    pay_what_you_can: "true",
  }); // prettier-ignore
  expect(body.getAll("pickup_day_ids[]")).toEqual(["1", "2"]);
  expect((body.get("image") as File).name).toBe("loaf.jpg");

  // on the menu, and the form is gone
  expect(await screen.findByTestId("menu-item-card-200")).toBeTruthy();
  expect(
    within(feedback()).getByText("Created and added Olive Sourdough.")
  ).toBeTruthy();
  expect(screen.queryByRole("form", { name: "Create a new item" })).toBeNull();

  // off the menu again, it's in the picker's list from now on
  currentMenu = menuResponse;
  const row = within(screen.getByTestId("menu-item-card-200"));
  await user.click(row.getByRole("button", { name: /^More for / }));
  await user.click(row.getByRole("button", { name: "Remove from menu" }));
  await waitFor(() =>
    expect(screen.queryByTestId("menu-item-card-200")).toBeNull()
  );
  await user.type(addBar(), "olive");
  expect(results()[0]).toContain("Olive Sourdough");
});

test("the new item form checks its fields before sending", async () => {
  const user = userEvent.setup();
  await renderBuilder();

  await user.click(addBar());
  await user.click(screen.getByRole("option", { name: "+ Create a new item" }));
  const form = within(screen.getByRole("form", { name: "Create a new item" }));

  await user.clear(form.getByLabelText("Price ($)"));
  await user.clear(form.getByLabelText("Credits"));
  const pdf = new File(["%PDF"], "menu.pdf", { type: "application/pdf" });
  // applyAccept: false so the picker's accept="image/*" doesn't drop the file
  await userEvent
    .setup({ applyAccept: false })
    .upload(form.getByLabelText("Photo"), pdf);
  await user.click(form.getByRole("button", { name: "Create and add" }));

  expect(form.getByText("Name is needed.")).toBeTruthy();
  expect(form.getByText("Price must be more than $0.")).toBeTruthy();
  expect(form.getByText("Credits must be 1 or more.")).toBeTruthy();
  expect(
    form.getByText("Photo needs to be a picture (JPEG, PNG, HEIC or WebP).")
  ).toBeTruthy();
  expect(postMock).not.toHaveBeenCalled();

  await user.click(form.getByRole("button", { name: "Cancel" }));
  expect(screen.queryByRole("form", { name: "Create a new item" })).toBeNull();
});

test("with no pickup days it asks for one first", async () => {
  currentMenu = menuWith((menu) => {
    menu.pickupDays = [];
    menu.menuItems = [];
  });
  await renderBuilder();

  expect(screen.getByText("Add a pickup day first.")).toBeTruthy();
  expect(screen.queryByRole("combobox", { name: "Add an item" })).toBeNull();
  // the day form is open and starts on the week's Thursday, closing the
  // shop's lead time (27 hours) before a noon pickup
  const form = within(screen.getByRole("form", { name: "Add a pickup day" }));
  expect((form.getByLabelText("Date") as HTMLInputElement).value).toBe(
    "2024-01-11"
  );
  expect((form.getByLabelText("Pickup at") as HTMLInputElement).value).toBe(
    "12:00"
  );
  expect((form.getByLabelText("Orders close") as HTMLInputElement).value).toBe(
    "09:00"
  );
  expect((form.getByLabelText("On") as HTMLSelectElement).value).toBe("1");
});

// Maya got a 422 copying a menu (2026-11-15): /admin checks the CSRF token
// and this form is a plain POST, so the token has to be in the form body.
test("copy from menu form posts the CSRF token", async () => {
  const meta = document.createElement("meta");
  meta.name = "csrf-token";
  meta.content = "token-from-the-page";
  document.head.appendChild(meta);
  try {
    await renderBuilder();

    const form = screen
      .getByText("Copy from a past menu")
      .closest("section")
      ?.querySelector("form");
    expect(form?.getAttribute("action")).toBe("/admin/menus/42/copy_from");
    expect(form?.getAttribute("method")).toBe("POST");
    const field = form?.querySelector<HTMLInputElement>(
      'input[name="authenticity_token"]'
    );
    expect(field?.value).toBe("token-from-the-page");
  } finally {
    meta.remove();
  }
});

test("copy from menu defaults are wired up", async () => {
  await renderBuilder();

  // With items on the menu, copying is tucked under "More" with Clear all.
  const copySection = screen
    .getByText("Copy from a past menu")
    .closest("section");
  if (!copySection) {
    throw new Error("Expected copy-from section to be present");
  }
  expect(copySection.closest("details")).toBeTruthy();
  const copyForm = within(copySection);

  // The menu selector should exist and be required. Nothing is picked for
  // you on a menu that already has items.
  const select = await copyForm.findByRole<HTMLSelectElement>("combobox", {
    name: "Menu:",
  });
  expect(select.required).toBe(true);
  await waitFor(() => expect(select.options).toHaveLength(3));
  expect(select.value).toBe("");
  expect(select.options[1].textContent).toBe(
    "24w01 - week1 - Wed, Fri - 9 items"
  );

  // All note copy checkboxes should be present and default checked.
  for (const name of ["Subscriber", "Menu", "Day of"]) {
    const checkbox = copyForm.getByRole("checkbox", {
      name,
    }) as HTMLInputElement;
    expect(checkbox.checked).toBe(true);
  }

  // The helper hint should be visible so the behavior is clear to admins.
  expect(
    copyForm.getByText(/Copying .* override an existing note/i)
  ).toBeTruthy();
});

test("an empty menu offers last week's menu to copy, right there", async () => {
  currentMenu = menuWith((menu) => {
    menu.menuItems = [];
  });
  await renderBuilder();

  const copySection = screen
    .getByText("Copy from a past menu")
    .closest("section")!;
  expect(copySection.closest("details")).toBeNull();
  const select = within(copySection).getByRole<HTMLSelectElement>("combobox", {
    name: "Menu:",
  });
  // last week's menu comes picked once the list loads
  await waitFor(() => expect(select.isConnected && select.value).toBe("41"));
  // the list of menus is fetched once, not with the menu
  expect(
    getMock.mock.calls.filter(([url]) => String(url).includes("copy_sources"))
  ).toHaveLength(1);
  // nothing to clear, nothing to filter
  expect(screen.queryByRole("button", { name: /Clear all/i })).toBeNull();
});

test("a brand-new menu (no days, no items) offers the copy before anything else", async () => {
  currentMenu = menuWith((menu) => {
    menu.menuItems = [];
    menu.pickupDays = [];
  });
  await renderBuilder();

  const copy = screen.getByText("Copy from a past menu");
  const days = screen.getByRole("heading", { name: "Pickup days" });
  // the copy brings its pickup days along, so it comes first
  expect(
    copy.compareDocumentPosition(days) & Node.DOCUMENT_POSITION_FOLLOWING
  ).toBeTruthy();
  expect(screen.getAllByText("Copy from a past menu")).toHaveLength(1);
  expect(screen.getByText(/Add a pickup day first/)).toBeTruthy();
});
