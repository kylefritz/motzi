// The phone top bar of /admin (entrypoints/admin_mobile.ts): the site title,
// the current section's name and one "Menu" button that opens ActiveAdmin's
// tabs as a full-width drawer. On a desktop the same markup stays a row of
// tabs. The look is in app/assets/stylesheets/admin/_mobile.scss ("Header").

// The phone breakpoint, the same as $phone in admin/_tokens.scss.
export const PHONE_QUERY = "(max-width: 768px)";

// A group (Credits, Advanced) with more pages than this starts folded in the
// drawer, unless the current page is one of them.
export const MAX_OPEN_GROUP = 4;

const DRAWER_ID = "am-drawer";

const text = (el: Element | null | undefined): string =>
  (el?.textContent || "").replace(/\s+/g, " ").trim();

const phoneNow = (): boolean =>
  typeof window.matchMedia === "function" &&
  window.matchMedia(PHONE_QUERY).matches;

// The link of the tab the page belongs to: the page itself, not the group
// (ActiveAdmin marks both "Advanced" and "Activity" as current).
export function currentLink(header: Element): HTMLAnchorElement | null {
  return header.querySelector<HTMLAnchorElement>(
    "#tabs li.current:not(.has_nested) > a"
  );
}

export function currentSection(header: Element): string {
  return text(currentLink(header));
}

export function groupStartsOpen(group: Element): boolean {
  if (group.querySelector(":scope > ul li.current")) return true;
  return group.querySelectorAll(":scope > ul > li").length <= MAX_OPEN_GROUP;
}

export interface NavDrawer {
  open(): void;
  close(returnFocus?: boolean): void;
  isOpen(): boolean;
}

// Builds the bar and the drawer inside ActiveAdmin's #header. `isPhone` says
// whether the drawer layout is showing (a test passes its own). Returns null
// when the header already has one.
export function setupNavDrawer(
  header: HTMLElement,
  isPhone: () => boolean = phoneNow
): NavDrawer | null {
  if (header.querySelector(".am-nav-toggle")) return null;
  const doc = header.ownerDocument;
  const root = doc.documentElement;

  const toggle = doc.createElement("button");
  toggle.type = "button";
  toggle.className = "am-nav-toggle";
  toggle.textContent = "Menu";
  toggle.setAttribute("aria-expanded", "false");
  toggle.setAttribute("aria-controls", DRAWER_ID);

  const section = currentSection(header);

  // The tabs and the utility links (account, log out) move into one <nav>.
  // On a desktop it is display: contents, so the header row is unchanged.
  const drawer = doc.createElement("nav");
  drawer.id = DRAWER_ID;
  drawer.className = "am-drawer";
  drawer.setAttribute("aria-label", "Admin");
  header
    .querySelectorAll(":scope > #tabs, :scope > #utility_nav")
    .forEach((list) => drawer.append(list));

  const backdrop = doc.createElement("div");
  backdrop.className = "am-backdrop";

  const title = header.querySelector("#site_title");
  const bar: Element[] = [];
  if (section) {
    const label = doc.createElement("span");
    label.className = "am-section";
    label.textContent = section;
    bar.push(label);
  }
  bar.push(toggle, drawer, backdrop);
  if (title) title.after(...bar);
  else header.prepend(...bar);

  currentLink(header)?.setAttribute("aria-current", "page");

  const isOpen = () => header.classList.contains("am-nav-open");

  function set(open: boolean) {
    header.classList.toggle("am-nav-open", open);
    // the page behind the drawer doesn't scroll
    root.classList.toggle("am-nav-locked", open);
    toggle.setAttribute("aria-expanded", String(open));
    toggle.textContent = open ? "Close" : "Menu";
  }

  function open() {
    if (isOpen()) return;
    set(true);
    drawer.scrollTop = 0;
    const current = drawer.querySelector<HTMLElement>("[aria-current]");
    if (current && typeof current.scrollIntoView === "function")
      current.scrollIntoView({ block: "center" });
  }

  function close(returnFocus = false) {
    if (!isOpen()) return;
    set(false);
    if (returnFocus) toggle.focus();
  }

  toggle.addEventListener("click", () => (isOpen() ? close() : open()));
  backdrop.addEventListener("click", () => close());

  doc.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || !isOpen()) return;
    // back to the button, unless focus is somewhere else on the page
    const active = doc.activeElement;
    close(!active || active === doc.body || header.contains(active));
  });

  // Tabbing past the last link would land on the page under the drawer.
  header.addEventListener("focusout", (event) => {
    const next = event.relatedTarget;
    if (isOpen() && next instanceof Node && !header.contains(next)) close();
  });

  // A link was followed: closed when the page comes back (new tab, or the
  // back button restoring this page as it was).
  drawer.addEventListener("click", (event) => {
    const link =
      event.target instanceof HTMLElement ? event.target.closest("a") : null;
    if (link && link.getAttribute("href") !== "#") close();
  });
  window.addEventListener("pageshow", (event) => {
    if ((event as PageTransitionEvent).persisted) close();
  });

  // Rotated or resized past the breakpoint: there is no drawer on a desktop.
  const media =
    typeof window.matchMedia === "function"
      ? window.matchMedia(PHONE_QUERY)
      : null;
  media?.addEventListener?.("change", () => {
    if (!isPhone()) close();
  });

  return { open, close, isOpen };
}

// Credits / Advanced open on hover, which a touch screen doesn't have.
// In the phone drawer each is a row that shows or hides its pages
// (li.am-expanded); on a wider touch screen the first tap opens the dropdown
// (li.open) and a tap elsewhere closes it.
export function setupNestedMenus(
  header: HTMLElement,
  isPhone: () => boolean = phoneNow
): number {
  const groups = Array.from(
    header.querySelectorAll<HTMLElement>("ul.tabs > li.has_nested")
  );
  const links = new Map<HTMLElement, HTMLAnchorElement>();

  const sync = () =>
    links.forEach((link, li) => {
      const shown = li.classList.contains(isPhone() ? "am-expanded" : "open");
      link.setAttribute("aria-expanded", String(shown));
    });

  groups.forEach((li) => {
    const link = li.querySelector<HTMLAnchorElement>(":scope > a");
    if (!link || link.dataset.amNested) return;
    link.dataset.amNested = "1";
    links.set(li, link);
    // a group with no page of its own is a button, not a link
    if (link.getAttribute("href") === "#") link.setAttribute("role", "button");
    li.classList.toggle("am-expanded", groupStartsOpen(li));

    link.addEventListener("click", (event) => {
      const cls = isPhone() ? "am-expanded" : "open";
      // a group that is also a page: the second tap follows the link
      if (link.getAttribute("href") !== "#" && li.classList.contains(cls))
        return;
      event.preventDefault();
      if (!isPhone())
        groups.forEach(
          (other) => other !== li && other.classList.remove("open")
        );
      li.classList.toggle(cls);
      sync();
    });
  });
  if (links.size === 0) return 0;
  sync();

  header.ownerDocument.addEventListener("click", (event) => {
    if (
      event.target instanceof HTMLElement &&
      event.target.closest("li.has_nested")
    )
      return;
    groups.forEach((li) => li.classList.remove("open"));
    sync();
  });
  if (typeof window.matchMedia === "function")
    window.matchMedia(PHONE_QUERY).addEventListener?.("change", sync);

  return links.size;
}
