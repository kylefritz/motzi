import React from "react";
import { beforeEach, expect, mock, test } from "bun:test";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import type { AdminUserSearchResult } from "../../app/javascript/types/api";

const meg: AdminUserSearchResult = {
  id: 7,
  name: "Meg Baker",
  email: "meg@example.com",
  additionalEmail: null,
  creditBalance: 12,
  receiveWeeklyMenu: true,
  lastOrderAt: "2025-12-28T10:00:00-05:00",
  lastMenuName: "Weekly Menu 12/30",
  recentOrders: 9,
};
const megan: AdminUserSearchResult = {
  id: 8,
  name: "Megan Rye",
  email: "megan@example.com",
  additionalEmail: "rye@example.com",
  creditBalance: -2,
  receiveWeeklyMenu: false,
  lastOrderAt: null,
  lastMenuName: null,
  recentOrders: 0,
};

type GetConfig = { params: { q?: string; ids?: number } };
const getMock = mock((_url: string, _config: GetConfig) =>
  Promise.resolve({ data: [meg, megan] })
);
mock.module("axios", () => ({ default: { get: getMock } }));

beforeEach(() => {
  getMock.mockClear();
  getMock.mockImplementation((_url: string, config: GetConfig) =>
    Promise.resolve({ data: config.params.ids ? [megan] : [meg, megan] })
  );
});

async function renderPicker(props: { initialUserId?: number } = {}) {
  const { default: UserPicker } =
    await import("../../app/javascript/packs/userPicker/UserPicker");
  const utils = render(
    <form data-testid="form">
      <UserPicker name="credit_item[user_id]" debounceMs={0} {...props} />
    </form>
  );
  const hidden = () =>
    utils.container.querySelector<HTMLInputElement>(
      "input[name='credit_item[user_id]']"
    )!;
  return { ...utils, hidden };
}

test("searches as you type and shows order context in each row", async () => {
  const user = userEvent.setup();
  await renderPicker();

  await user.type(screen.getByRole("combobox"), "meg");

  const options = await screen.findAllByRole("option");
  expect(options).toHaveLength(2);
  expect(getMock).toHaveBeenLastCalledWith("/admin/users/search.json", {
    params: { q: "meg" },
  });
  expect(options[0].textContent).toContain("Meg Baker");
  expect(options[0].textContent).toContain("meg@example.com");
  expect(options[0].textContent).toContain("12 cr");
  expect(options[0].textContent).toContain(
    "Last order Dec 28, 2025 (Weekly Menu 12/30)"
  );
  expect(options[0].textContent).toContain("9 orders in 3 mo");
  expect(options[0].textContent).toContain("gets weekly menu");
  expect(options[1].textContent).toContain("No orders yet");
  expect(options[1].textContent).toContain("rye@example.com");
});

test("arrow keys and enter pick a member without submitting the form", async () => {
  const user = userEvent.setup();
  const onSubmit = mock((e: Event) => e.preventDefault());
  const { hidden, getByTestId } = await renderPicker();
  getByTestId("form").addEventListener("submit", onSubmit);

  await user.type(screen.getByRole("combobox"), "meg");
  await screen.findAllByRole("option");
  await user.keyboard("{ArrowDown}");
  expect(screen.getAllByRole("option")[1].getAttribute("aria-selected")).toBe(
    "true"
  );
  await user.keyboard("{Enter}");

  expect(onSubmit).not.toHaveBeenCalled();
  expect(hidden().value).toBe("8");
  expect(screen.getByTestId("user-picker-selected").textContent).toContain(
    "Megan Rye"
  );
  expect(screen.queryByRole("combobox")).toBeNull();
});

test("escape closes the results", async () => {
  const user = userEvent.setup();
  await renderPicker();

  await user.type(screen.getByRole("combobox"), "meg");
  await screen.findAllByRole("option");
  await user.keyboard("{Escape}");

  expect(screen.queryAllByRole("option")).toHaveLength(0);
});

test("clicking a row picks it; Change starts over", async () => {
  const user = userEvent.setup();
  const { hidden } = await renderPicker();

  await user.type(screen.getByRole("combobox"), "meg");
  await user.click((await screen.findAllByRole("option"))[0]);
  expect(hidden().value).toBe("7");

  await user.click(screen.getByRole("button", { name: "Change" }));
  expect(hidden().value).toBe("");
  expect(screen.getByRole("combobox")).toBeTruthy();
});

test("escape after Change puts the member back", async () => {
  const user = userEvent.setup();
  const { hidden } = await renderPicker();

  await user.type(screen.getByRole("combobox"), "meg");
  await user.click((await screen.findAllByRole("option"))[0]);
  await user.click(screen.getByRole("button", { name: "Change" }));
  await waitFor(() =>
    expect(document.activeElement).toBe(screen.getByRole("combobox"))
  );
  await user.keyboard("{Escape}");

  expect(hidden().value).toBe("7");
});

test("says so when nothing matches", async () => {
  const user = userEvent.setup();
  getMock.mockImplementation(() => Promise.resolve({ data: [] }));
  await renderPicker();

  await user.type(screen.getByRole("combobox"), "zzz");

  expect(await screen.findByText("No members match.")).toBeTruthy();
});

test("a preselected member is looked up and shown", async () => {
  const { hidden } = await renderPicker({ initialUserId: 8 });

  await waitFor(() => expect(hidden().value).toBe("8"));
  expect(getMock).toHaveBeenCalledWith("/admin/users/search.json", {
    params: { ids: 8 },
  });
  expect(screen.getByTestId("user-picker-selected").textContent).toContain(
    "-2 cr"
  );
});

test("search-box mode: picking a member opens them; the box keeps its name for a full search", async () => {
  const user = userEvent.setup();
  const { default: UserPicker } =
    await import("../../app/javascript/packs/userPicker/UserPicker");
  const chosen: AdminUserSearchResult[] = [];
  const onSubmit = mock((event: React.FormEvent) => event.preventDefault());
  const { container } = render(
    <form onSubmit={onSubmit}>
      <UserPicker
        name="search"
        debounceMs={0}
        initialQuery="old search"
        onChoose={(picked) => chosen.push(picked)}
      />
    </form>
  );

  // no hidden field: the search box itself is the form's `search`
  const box = screen.getByRole("combobox") as HTMLInputElement;
  expect(box.name).toBe("search");
  expect(box.value).toBe("old search");
  expect(container.querySelector("input[type=hidden]")).toBeNull();

  // Enter on a result opens that member instead of submitting
  await user.clear(box);
  await user.type(box, "meg");
  await screen.findAllByRole("option");
  await user.keyboard("{ArrowDown}{Enter}");
  expect(chosen.map((u) => u.id)).toEqual([megan.id]);
  expect(onSubmit).not.toHaveBeenCalled();

  // with no matches, Enter runs the full search
  getMock.mockImplementation(() => Promise.resolve({ data: [] }));
  await user.clear(box);
  await user.type(box, "zzz");
  await screen.findByText("No members match.");
  await user.keyboard("{Enter}");
  expect(onSubmit).toHaveBeenCalledTimes(1);
});
