// Responsive shell for /admin: plain DOM, no dependencies. Loaded on every
// ActiveAdmin page by config/initializers/active_admin_mobile.rb. Everything
// here only adds classes, labels and buttons; the look (and the 768px
// breakpoint) is in app/assets/stylesheets/admin/_mobile.scss.
import { filtersActive, isDeleteLink, stampTables } from "../lib/adminMobile";

function button(label: string, className: string): HTMLButtonElement {
  const el = document.createElement("button");
  el.type = "button";
  el.className = className;
  el.textContent = label;
  el.setAttribute("aria-expanded", "false");
  return el;
}

// "Menu" button in the header: opens the tabs as a full-width list on a phone.
function addNavToggle() {
  const header = document.getElementById("header");
  if (!header || header.querySelector(".am-nav-toggle")) return;
  const toggle = button("Menu", "am-nav-toggle");
  toggle.setAttribute("aria-controls", "tabs");
  toggle.addEventListener("click", () => {
    const open = header.classList.toggle("am-nav-open");
    toggle.setAttribute("aria-expanded", String(open));
    toggle.textContent = open ? "Close" : "Menu";
  });
  const title = header.querySelector("#site_title");
  if (title) title.after(toggle);
  else header.prepend(toggle);
}

// Credits / Advanced open on hover, which a touch screen doesn't have: the
// first tap opens the sub-menu, a tap elsewhere closes it.
function addNestedMenus() {
  const parents = document.querySelectorAll<HTMLElement>(
    "#header ul.tabs > li.has_nested"
  );
  parents.forEach((li) => {
    const link = li.querySelector<HTMLAnchorElement>(":scope > a");
    if (!link || link.dataset.amNested) return;
    link.dataset.amNested = "1";
    link.setAttribute("aria-haspopup", "true");
    link.addEventListener("click", (event) => {
      if (link.getAttribute("href") !== "#" && li.classList.contains("open"))
        return;
      event.preventDefault();
      parents.forEach(
        (other) => other !== li && other.classList.remove("open")
      );
      li.classList.toggle("open");
    });
  });
  if (parents.length === 0) return;
  document.addEventListener("click", (event) => {
    if (
      event.target instanceof Element &&
      event.target.closest("li.has_nested")
    )
      return;
    parents.forEach((li) => li.classList.remove("open"));
  });
}

// Sidebar sections (Filters) collapse behind a button on a phone.
function addSidebarToggles() {
  const on = filtersActive(window.location.search);
  document
    .querySelectorAll<HTMLElement>("#sidebar .sidebar_section")
    .forEach((section) => {
      if (section.querySelector(":scope > .am-sidebar-toggle")) return;
      const title = (
        section.querySelector(":scope > h3")?.textContent || "More"
      ).trim();
      const isFilters = section.id === "filters_sidebar_section";
      const toggle = button(
        isFilters && on ? `${title} · on` : title,
        "am-sidebar-toggle"
      );
      toggle.addEventListener("click", () => {
        const open = section.classList.toggle("am-open");
        toggle.setAttribute("aria-expanded", String(open));
      });
      section.prepend(toggle);
    });
}

// Delete is never the loud button: mark it so CSS can quiet it and move it
// away from Edit.
function markDeleteActions() {
  document
    .querySelectorAll<HTMLElement>("#title_bar .action_item")
    .forEach((item) => {
      const link = item.querySelector("a");
      if (link && isDeleteLink(link)) item.classList.add("am-danger-item");
    });
}

function init() {
  addNavToggle();
  addNestedMenus();
  addSidebarToggles();
  markDeleteActions();
  stampTables(document);
  document.body.classList.add("am-js");
}

if (document.readyState === "loading")
  document.addEventListener("DOMContentLoaded", init);
else init();
