import React from "react";
import { afterEach, beforeEach, expect, mock, test } from "bun:test";
import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import mockMenuJson from "./mockMenuJson";

const menuResponse = mockMenuJson();

const getMock = mock(() => Promise.resolve({ data: menuResponse }));
// buying credits (buy/App posts to /credit_items.json)
const postMock = mock((_url: string, _data: unknown) =>
  Promise.resolve({
    data: { creditItem: { stripeReceiptUrl: "/receipt", id: 1 } } as unknown,
  })
);

mock.module("axios", () => ({
  default: Object.assign(
    mock(() => Promise.resolve({ data: menuResponse })),
    {
      get: getMock,
      post: postMock,
    }
  ),
}));

const reportExceptionMock = mock(
  (_err: unknown, _context?: Record<string, unknown>) => {}
);

// Three levels up — test/javascript/menu → repo root. A 2-up path would
// resolve to a nonexistent file and the mock would silently not intercept.
mock.module("../../../app/javascript/lib/errorReporter", () => ({
  reportException: reportExceptionMock,
  reportError: () => {},
  installGlobalErrorReporter: () => {},
}));

const networkError = (message: string) => () =>
  Promise.reject(new Error(message)); // no .response — axios network failure

// The real backoff is 0.5s then 1.5s. Tests zero it (as MarketPlace.test does
// with buy/Card's resumeRetry) so they don't sleep through it.
let defaultRetryDelays: number[] | undefined;
async function importApp() {
  const { default: App, menuFetchRetry } = await import("menu/App");
  defaultRetryDelays ??= [...menuFetchRetry.delaysMs];
  menuFetchRetry.delaysMs = [0, 0];
  return App;
}

afterEach(async () => {
  cleanup();
  if (defaultRetryDelays) {
    const { menuFetchRetry } = await import("menu/App");
    menuFetchRetry.delaysMs = defaultRetryDelays;
  }
});

beforeEach(() => {
  getMock.mockClear();
  postMock.mockClear();
  getMock.mockImplementation(() => Promise.resolve({ data: menuResponse }));
  reportExceptionMock.mockClear();
  window.history.pushState({}, "", "/menu");
});

test("retries a network error and recovers without reporting", async () => {
  getMock.mockImplementationOnce(networkError("Network Error recovers"));
  const App = await importApp();
  expect(defaultRetryDelays).toStrictEqual([500, 1500]);

  render(<App />);

  await waitFor(() => expect(getMock).toHaveBeenCalledTimes(2));
  await waitFor(() =>
    expect(screen.queryByText("We can't load the menu")).toBeNull()
  );
  expect(reportExceptionMock).not.toHaveBeenCalled();
});

test("reports and shows error once retries are exhausted", async () => {
  getMock.mockImplementation(networkError("Network Error exhausted"));
  const App = await importApp();

  render(<App />);

  await waitFor(() =>
    expect(screen.getByText("We can't load the menu")).toBeTruthy()
  );
  expect(getMock).toHaveBeenCalledTimes(3);
  expect(reportExceptionMock).toHaveBeenCalledTimes(1);

  const context = reportExceptionMock.mock.calls[0][1]!;
  expect(context.kind).toBe("menu_fetch");
  expect(context.attempts).toBe(3);
  expect(typeof context.online).toBe("boolean");
});

test("does not retry HTTP errors", async () => {
  getMock.mockImplementation(() => {
    const err = new Error("Request failed with status code 500") as Error & {
      response?: { status: number };
    };
    err.response = { status: 500 };
    return Promise.reject(err);
  });
  const App = await importApp();

  render(<App />);

  await waitFor(() =>
    expect(screen.getByText("We can't load the menu")).toBeTruthy()
  );
  expect(getMock).toHaveBeenCalledTimes(1);
  expect(reportExceptionMock).toHaveBeenCalledTimes(1);
});

test("?tab=email opens Email Settings while a holiday menu is open", async () => {
  const holiday = mockMenuJson({ order: false });
  holiday.menu.name = "Passover Pre-Order";
  getMock.mockImplementation(() =>
    Promise.resolve({ data: { ...menuResponse, holidayMenu: holiday.menu } })
  );
  window.history.pushState({}, "", "/menu?tab=email");
  const App = await importApp();

  render(<App />);

  await waitFor(() => expect(screen.getByText("Email Settings")).toBeTruthy());
});

// #489: with a pizza menu on the page, /pizza.json gives the Pizza tab
const pizzaResponse = {
  menu: {
    id: 9,
    name: "Pizza Mazone",
    menuNote: null,
    opensAt: null,
    maxPerOrder: 2,
    isCurrent: true,
    notOpenYet: false,
    orderingClosed: false,
    orderingStatus: "open",
    inService: false,
    serviceNote: null,
    serviceCutoffMinutes: 5,
    adminCanOrder: false,
  },
  pickupDays: [],
  modifiers: [],
  items: [],
  myOrders: [],
  member: null,
  placedOrder: null,
};

test("a pizza menu adds the Pizza tab, opened by #pizza", async () => {
  getMock.mockImplementation(((url: string) =>
    Promise.resolve({
      data: url === "/pizza.json" ? pizzaResponse : menuResponse,
    })) as any);
  window.history.pushState({}, "", "/menu?uid=abc#pizza");
  const App = await importApp();

  render(<App pizzaMenuId={9} />);

  const tab = await screen.findByRole("tab", { name: /^Pizza$/ });
  expect(tab.getAttribute("aria-selected")).toBe("true");
  expect(getMock).toHaveBeenCalledWith("/pizza.json", {
    params: { menu_id: 9, uid: "abc" },
  });
});

test("a pizza menu that fails to load leaves the tab out", async () => {
  getMock.mockImplementation(((url: string) =>
    url === "/pizza.json"
      ? Promise.reject(new Error("pizza down"))
      : Promise.resolve({ data: menuResponse })) as any);
  const App = await importApp();

  render(<App pizzaMenuId={9} />);

  await waitFor(() => expect(reportExceptionMock).toHaveBeenCalledTimes(1));
  expect(reportExceptionMock.mock.calls[0][1]!.kind).toBe("pizza_fetch");
  expect(screen.queryByRole("tab", { name: /Pizza/ })).toBeNull();
});

// error_events #4227, #4229: one dropped request on a phone, and the Pizza tab
// was gone for the whole visit. The menu's own fetch already retried.
test("a dropped pizza request is retried, and the tab shows", async () => {
  let pizzaCalls = 0;
  getMock.mockImplementation(((url: string) => {
    if (url !== "/pizza.json") return Promise.resolve({ data: menuResponse });
    pizzaCalls += 1;
    return pizzaCalls === 1
      ? Promise.reject(new Error("Network Error"))
      : Promise.resolve({ data: pizzaResponse });
  }) as any);
  const App = await importApp();

  render(<App pizzaMenuId={9} />);

  expect(await screen.findByRole("tab", { name: /^Pizza$/ })).toBeTruthy();
  expect(pizzaCalls).toBe(2);
  expect(reportExceptionMock).not.toHaveBeenCalled();
});

test("a pizza server error isn't retried", async () => {
  let pizzaCalls = 0;
  getMock.mockImplementation(((url: string) => {
    if (url !== "/pizza.json") return Promise.resolve({ data: menuResponse });
    pizzaCalls += 1;
    return Promise.reject(
      Object.assign(new Error("Request failed with status code 500"), {
        response: { status: 500 },
      })
    );
  }) as any);
  const App = await importApp();

  render(<App pizzaMenuId={9} />);

  await waitFor(() => expect(reportExceptionMock).toHaveBeenCalledTimes(1));
  expect(pizzaCalls).toBe(1);
});

// error_events #4204, #4220, #4225: menu.json said there was a newer release,
// so the page reloaded (#613) while pizza.json was still loading. Safari fails
// the request a reload cuts off with "Network Error", which isn't an error.
test("a pizza request cut off by the new-release reload isn't reported", async () => {
  const meta = document.createElement("meta");
  meta.name = "motzi-release";
  meta.content = "old-release";
  document.head.append(meta);
  window.sessionStorage.clear();
  let cutOffPizza: (err: Error) => void = () => {};
  getMock.mockImplementation(((url: string) =>
    url === "/pizza.json"
      ? new Promise((_resolve, reject) => (cutOffPizza = reject))
      : Promise.resolve({
          data: { ...menuResponse, release: "new-release" },
        })) as any);
  try {
    const App = await importApp();
    render(<App pizzaMenuId={9} />);
    // set just before the page reloads
    await waitFor(() =>
      expect(window.sessionStorage.getItem("motzi-reloaded-for-release")).toBe(
        "new-release"
      )
    );

    await act(async () => cutOffPizza(new Error("Network Error")));

    expect(reportExceptionMock).not.toHaveBeenCalled();
  } finally {
    meta.remove();
    window.sessionStorage.clear();
  }
});

// Codex review on #491: buying credits refreshed only the menu, so the Pizza
// tab kept the old balance and said "Not enough credits"
test("buying credits refreshes the pizza balance as well as the menu's", async () => {
  const pizzaWithCredits = (credits: number) => ({
    ...pizzaResponse,
    pickupDays: [
      {
        id: 40,
        pickupAt: "2099-12-10T18:00:00-05:00",
        pickupEndAt: "2099-12-10T18:30:00-05:00",
        orderDeadlineAt: "2099-12-10T16:00:00-05:00",
        slotMinutes: 10,
        slotCapacity: 2,
        orderingClosed: false,
        inService: false,
        slots: [
          {
            at: "2099-12-10T18:00:00-05:00",
            remaining: 2,
            bookable: true,
            closesAt: null,
          },
        ],
      },
    ],
    member: {
      firstName: "Kyle",
      email: "kyle@example.com",
      hasPhone: true,
      credits,
      canPayWithCredits: true,
    },
  });
  let pizzaCredits = 2;
  let menuCredits = 9;
  getMock.mockImplementation(((url: string) =>
    Promise.resolve({
      data:
        url === "/pizza.json"
          ? pizzaWithCredits(pizzaCredits)
          : {
              ...menuResponse,
              user: { ...menuResponse.user!, credits: menuCredits },
            },
    })) as any);
  window.gon = { stripeApiKey: "test-key" };
  window.history.pushState({}, "", "/menu#pizza");
  const App = await importApp();
  const user = userEvent.setup();

  render(<App pizzaMenuId={9} />);
  expect(await screen.findByText("You have 2")).toBeTruthy();
  const pizzaFetches = () =>
    getMock.mock.calls.filter(
      (call) => (call as unknown[])[0] === "/pizza.json"
    ).length;
  expect(pizzaFetches()).toBe(1);

  // the header's Buy more, on the Pizza tab
  await user.click(screen.getByRole("button", { name: "Buy more" }));
  await act(async () => {
    await user.click(screen.getByRole("button", { name: /\$46\.00/ }));
  });
  await act(async () => {
    fireEvent.change(screen.getByTestId("payment-element"), {
      target: { value: "4111" },
    });
  });
  pizzaCredits = 15;
  menuCredits = 22;
  await act(async () => {
    await user.click(
      screen.getByRole("button", { name: /Charge credit card/ })
    );
  });

  await waitFor(() => expect(postMock).toHaveBeenCalled());
  await waitFor(() => expect(pizzaFetches()).toBe(2));
  expect(await screen.findByText("You have 15")).toBeTruthy();
  expect(screen.getByText("22")).toBeTruthy(); // the header's balance
});
