import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  currentSection,
  groupStartsOpen,
  setupNavDrawer,
  setupNestedMenus,
} from "../../../app/javascript/lib/adminNavDrawer";

// ActiveAdmin's header, trimmed to what the script reads. `current` is the
// id of the tab the page belongs to.
function headerHtml(current: string): string {
  const cls = (id: string, extra = "") =>
    `class="menu_item${extra}${id === current ? " current" : ""}" id="${id}"`;
  const advanced = ["activity_feed", "cache", "comments", "emails", "settings"];
  const inAdvanced = advanced.includes(current);
  return `
    <div class="header" id="header">
      <h1 class="site_title" id="site_title"><a href="/admin">Motzi</a></h1>
      <ul class="header-item tabs" id="tabs">
        <li ${cls("dashboard")}><a href="/admin/dashboard">Dashboard</a></li>
        <li ${cls("users")}><a href="/admin/users">  Users </a></li>
        <li ${cls("credits", " has_nested")}>
          <a href="#">Credits</a>
          <ul class="menu">
            <li ${cls("credit_bundles")}><a href="/admin/credit_bundles">Bundles</a></li>
            <li ${cls("credit_items")}><a href="/admin/credit_items">Items</a></li>
          </ul>
        </li>
        <li class="menu_item has_nested${inAdvanced ? " current" : ""}" id="advanced">
          <a href="#">Advanced</a>
          <ul class="menu">
            ${advanced
              .map(
                (id) =>
                  `<li ${cls(id)}><a href="/admin/${id}" id="link_${id}">${id}</a></li>`
              )
              .join("")}
          </ul>
        </li>
      </ul>
      <ul class="header-item tabs" id="utility_nav">
        <li class="menu_item" id="pizza_kitchen"><a href="/admin/pizza">Pizza kitchen</a></li>
        <li class="menu_item" id="current_user"><a href="/admin/users/1">Kyle</a></li>
        <li class="menu_item" id="logout"><a href="/users/sign_out">Logout</a></li>
      </ul>
    </div>
    <div id="active_admin_content"><a href="/admin/users/2" id="page-link">A member</a></div>`;
}

function mount(current = "users"): HTMLElement {
  document.body.innerHTML = headerHtml(current);
  return document.getElementById("header") as HTMLElement;
}

const toggleOf = (header: HTMLElement) =>
  header.querySelector(".am-nav-toggle") as HTMLButtonElement;

const press = (key: string) =>
  document.dispatchEvent(
    new window.KeyboardEvent("keydown", { key, bubbles: true })
  );

// clean before and after: later test files share this document (CI runs the
// files in a different order than a Mac, and a leftover admin nav broke them)
const reset = () => {
  document.body.innerHTML = "";
  document.documentElement.className = "";
};
beforeEach(reset);
afterEach(reset);

test("currentSection is the page's own tab, not the group it sits in", () => {
  expect(currentSection(mount("users"))).toBe("Users");
  expect(currentSection(mount("cache"))).toBe("cache");
  expect(currentSection(mount("nowhere"))).toBe("");
});

test("the bar gets the section name and a Menu button, in that order", () => {
  const header = mount("users");
  setupNavDrawer(header, () => true);

  const kids = Array.from(header.children).map((el) => el.id || el.className);
  expect(kids).toEqual([
    "site_title",
    "am-section",
    "am-nav-toggle",
    "am-drawer",
    "am-backdrop",
  ]);
  expect(header.querySelector(".am-section")?.textContent).toBe("Users");
  const toggle = toggleOf(header);
  expect(toggle.textContent).toBe("Menu");
  expect(toggle.getAttribute("aria-expanded")).toBe("false");
  expect(toggle.getAttribute("aria-controls")).toBe("am-drawer");
});

test("a page outside every tab has no section name", () => {
  const header = mount("nowhere");
  setupNavDrawer(header, () => true);

  expect(header.querySelector(".am-section")).toBeNull();
  expect(header.querySelector("[aria-current]")).toBeNull();
});

test("the tabs, then the utility links, move into one labelled nav", () => {
  const header = mount("users");
  setupNavDrawer(header, () => true);

  const drawer = header.querySelector("nav#am-drawer") as HTMLElement;
  expect(drawer.getAttribute("aria-label")).toBe("Admin");
  expect(Array.from(drawer.children).map((el) => el.id)).toEqual([
    "tabs",
    "utility_nav",
  ]);
  expect(
    Array.from(drawer.querySelectorAll("#utility_nav a")).map(
      (a) => a.textContent
    )
  ).toEqual(["Pizza kitchen", "Kyle", "Logout"]);
});

test("the current page's link is marked aria-current", () => {
  const header = mount("cache");
  setupNavDrawer(header, () => true);

  const marked = header.querySelectorAll("[aria-current]");
  expect(marked.length).toBe(1);
  expect(marked[0].id).toBe("link_cache");
  expect(marked[0].getAttribute("aria-current")).toBe("page");
});

test("Menu opens the drawer and locks the page; Close undoes both", () => {
  const header = mount("users");
  const drawer = setupNavDrawer(header, () => true);
  const toggle = toggleOf(header);

  toggle.click();
  expect(drawer?.isOpen()).toBe(true);
  expect(header.classList.contains("am-nav-open")).toBe(true);
  expect(document.documentElement.classList.contains("am-nav-locked")).toBe(
    true
  );
  expect(toggle.getAttribute("aria-expanded")).toBe("true");
  expect(toggle.textContent).toBe("Close");

  toggle.click();
  expect(drawer?.isOpen()).toBe(false);
  expect(header.classList.contains("am-nav-open")).toBe(false);
  expect(document.documentElement.classList.contains("am-nav-locked")).toBe(
    false
  );
  expect(toggle.getAttribute("aria-expanded")).toBe("false");
  expect(toggle.textContent).toBe("Menu");
});

test("Escape closes the drawer and puts focus back on the button", () => {
  const header = mount("users");
  const drawer = setupNavDrawer(header, () => true);
  const toggle = toggleOf(header);

  toggle.click();
  (header.querySelector("#link_cache") as HTMLElement).focus();
  press("Escape");

  expect(drawer?.isOpen()).toBe(false);
  expect(document.activeElement).toBe(toggle);
});

test("Escape with the drawer closed does nothing", () => {
  const header = mount("users");
  setupNavDrawer(header, () => true);
  const link = document.getElementById("page-link") as HTMLElement;
  link.focus();

  press("Escape");

  expect(document.activeElement).toBe(link);
  expect(header.classList.contains("am-nav-open")).toBe(false);
});

test("a tap on the page behind the drawer closes it", () => {
  const header = mount("users");
  const drawer = setupNavDrawer(header, () => true);

  drawer?.open();
  (header.querySelector(".am-backdrop") as HTMLElement).click();

  expect(drawer?.isOpen()).toBe(false);
});

test("focus leaving the header closes the drawer, moving inside it doesn't", () => {
  const header = mount("users");
  const drawer = setupNavDrawer(header, () => true);
  const toggle = toggleOf(header);
  drawer?.open();

  toggle.dispatchEvent(
    new window.FocusEvent("focusout", {
      bubbles: true,
      relatedTarget: header.querySelector("#link_cache"),
    })
  );
  expect(drawer?.isOpen()).toBe(true);

  toggle.dispatchEvent(
    new window.FocusEvent("focusout", {
      bubbles: true,
      relatedTarget: document.getElementById("page-link"),
    })
  );
  expect(drawer?.isOpen()).toBe(false);
});

test("following a link closes the drawer; a group's row doesn't", () => {
  const header = mount("users");
  const drawer = setupNavDrawer(header, () => true);
  setupNestedMenus(header, () => true);

  drawer?.open();
  (header.querySelector("#advanced > a") as HTMLElement).click();
  expect(drawer?.isOpen()).toBe(true);

  const link = header.querySelector("#link_cache") as HTMLElement;
  link.addEventListener("click", (event) => event.preventDefault());
  link.click();
  expect(drawer?.isOpen()).toBe(false);
});

test("setting up twice adds one button", () => {
  const header = mount("users");
  expect(setupNavDrawer(header, () => true)).not.toBeNull();
  expect(setupNavDrawer(header, () => true)).toBeNull();
  expect(setupNestedMenus(header, () => true)).toBe(2);
  expect(setupNestedMenus(header, () => true)).toBe(0);

  expect(header.querySelectorAll(".am-nav-toggle").length).toBe(1);
  expect(header.querySelectorAll(".am-drawer").length).toBe(1);
});

test("a short group starts open, a long one folded unless you're in it", () => {
  const header = mount("users");
  expect(groupStartsOpen(header.querySelector("#credits") as Element)).toBe(
    true
  );
  expect(groupStartsOpen(header.querySelector("#advanced") as Element)).toBe(
    false
  );

  const inside = mount("cache");
  expect(groupStartsOpen(inside.querySelector("#advanced") as Element)).toBe(
    true
  );
});

test("on a phone a group's row shows and hides its pages", () => {
  const header = mount("users");
  setupNavDrawer(header, () => true);
  setupNestedMenus(header, () => true);
  const advanced = header.querySelector("#advanced") as HTMLElement;
  const row = advanced.querySelector(":scope > a") as HTMLElement;
  const credits = header.querySelector("#credits") as HTMLElement;

  expect(row.getAttribute("role")).toBe("button");
  expect(row.getAttribute("aria-expanded")).toBe("false");
  expect(credits.classList.contains("am-expanded")).toBe(true);
  expect(
    credits.querySelector(":scope > a")?.getAttribute("aria-expanded")
  ).toBe("true");

  row.click();
  expect(advanced.classList.contains("am-expanded")).toBe(true);
  expect(row.getAttribute("aria-expanded")).toBe("true");
  // the other group is left as it was, and no desktop dropdown opens
  expect(credits.classList.contains("am-expanded")).toBe(true);
  expect(advanced.classList.contains("open")).toBe(false);

  row.click();
  expect(advanced.classList.contains("am-expanded")).toBe(false);
  expect(row.getAttribute("aria-expanded")).toBe("false");
});

test("on a wide touch screen a tap opens one dropdown, a tap elsewhere closes it", () => {
  const header = mount("users");
  setupNavDrawer(header, () => false);
  setupNestedMenus(header, () => false);
  const advanced = header.querySelector("#advanced") as HTMLElement;
  const credits = header.querySelector("#credits") as HTMLElement;
  const row = advanced.querySelector(":scope > a") as HTMLElement;

  expect(row.getAttribute("aria-expanded")).toBe("false");

  (credits.querySelector(":scope > a") as HTMLElement).click();
  row.click();
  expect(advanced.classList.contains("open")).toBe(true);
  expect(credits.classList.contains("open")).toBe(false);
  expect(row.getAttribute("aria-expanded")).toBe("true");

  (document.getElementById("page-link") as HTMLElement).dispatchEvent(
    new window.MouseEvent("click", { bubbles: true })
  );
  expect(advanced.classList.contains("open")).toBe(false);
  expect(row.getAttribute("aria-expanded")).toBe("false");
});
