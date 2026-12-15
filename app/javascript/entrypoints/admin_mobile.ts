// Responsive shell for /admin: plain DOM, no dependencies. Loaded on every
// ActiveAdmin page by config/initializers/active_admin_mobile.rb. Everything
// here only adds classes, labels and buttons (and wraps the header's tabs in
// a <nav>); the look (and the 768px breakpoint) is in
// app/assets/stylesheets/admin/_mobile.scss.
import { filtersActive, isDeleteLink, stampTables } from "../lib/adminMobile";
import { setupNavDrawer, setupNestedMenus } from "../lib/adminNavDrawer";
import { setupOrderItemsEditor } from "../lib/orderItemsEditor";
import { setupWhatsNewHighlight } from "../lib/whatsNewHighlight";
import { installGlobalErrorReporter } from "../lib/errorReporter";

// Browser errors on admin pages go to /admin/error_events like the member
// site's (application.ts). Safe to call twice: it installs once per page.
installGlobalErrorReporter();

// What's New "Show me" links (?whats_new=<key>) on every admin page
setupWhatsNewHighlight();

function button(label: string, className: string): HTMLButtonElement {
  const el = document.createElement("button");
  el.type = "button";
  el.className = className;
  el.textContent = label;
  el.setAttribute("aria-expanded", "false");
  return el;
}

// The phone top bar: site title, section name and a "Menu" button that opens
// the tabs as a drawer (lib/adminNavDrawer.ts).
function addNavDrawer() {
  const header = document.getElementById("header");
  if (!header) return;
  setupNavDrawer(header);
  setupNestedMenus(header);
  // What's new has a dot (something new): show it on the Menu button too,
  // since the tab itself is inside the closed drawer on a phone.
  if (header.querySelector(".whats-new-dot"))
    header.querySelector(".am-nav-toggle")?.classList.add("am-has-new");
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
  addNavDrawer();
  addSidebarToggles();
  markDeleteActions();
  stampTables(document);
  setupOrderItemsEditor(document);
  document.body.classList.add("am-js");
}

if (document.readyState === "loading")
  document.addEventListener("DOMContentLoaded", init);
else init();
