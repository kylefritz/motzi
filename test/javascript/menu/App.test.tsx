import React from "react";
import { afterEach, beforeEach, expect, mock, test } from "bun:test";
import { cleanup, render, screen, waitFor } from "@testing-library/react";

import mockMenuJson from "./mockMenuJson";

const menuResponse = mockMenuJson();

const getMock = mock(() => Promise.resolve({ data: menuResponse }));

mock.module("axios", () => ({
  default: Object.assign(
    mock(() => Promise.resolve({ data: menuResponse })),
    {
      get: getMock,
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

  const tab = await screen.findByRole("tab", { name: /Pizza Mazone/ });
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
