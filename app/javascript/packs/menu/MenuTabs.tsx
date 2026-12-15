import React, { useState, useEffect } from "react";
import styled from "styled-components";

import Layout from "./Layout";
import HolidayMenuTab from "./HolidayMenuTab";
import EmailSettings from "./EmailSettings";
import Subscription from "./Subscription";
import { BreadTabCard } from "./PizzaTab";
import { parse } from "../../lib/dates";
import { showHeaderLogo } from "../../lib/headerLogo";
import type {
  Menu as MenuType,
  MenuOrder,
  MenuUser,
  PreorderResponse,
  SaveOrder,
} from "../../types/api";

export type TabId = "regular" | "holiday" | "pizza";

type MenuTabsProps = {
  handleCreateHolidayOrder: SaveOrder;
  handleCreateRegularOrder: SaveOrder;
  holidayMenu: MenuType | null;
  holidayOrder: MenuOrder | null;
  isEditingOrder: boolean;
  regularMenu: MenuType | null;
  regularOrder: MenuOrder | null;
  setIsEditingOrder: React.Dispatch<React.SetStateAction<boolean>>;
  user: MenuUser | null;
  initialTab?: string;
  // the week's pizza menu (#489) and its tab's content (PizzaTab)
  pizza?: { data: PreorderResponse; panel: React.ReactNode } | null;
};

// The holiday tab's pickup dates, month written once per month:
// "12/17, 18, 19, 23", "12/30, 31, 1/2". Every day is listed (a range would
// suggest the days between). The full menu name is the heading inside.
export function tabDates(pickupDays: { pickupAt: string }[]): string {
  const days = pickupDays
    .map((d) => parse(d.pickupAt))
    .sort((a, b) => a.toMillis() - b.toMillis());
  const labels: string[] = [];
  let prev: (typeof days)[number] | null = null;
  for (const d of days) {
    if (prev && d.hasSame(prev, "day")) continue; // two pickups, one day
    labels.push(
      prev && d.hasSame(prev, "month") ? d.toFormat("d") : d.toFormat("L/d")
    );
    prev = d;
  }
  return labels.join(", ");
}

// "Thanksgiving Pre-Order 2026" → "thanksgiving-pre-order-2026"
export const menuSlug = (name: string) =>
  name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "");

const decodeHash = (hash: string) => {
  const raw = hash.replace(/^#/, "");
  try {
    return decodeURIComponent(raw);
  } catch {
    return raw; // malformed escape: match on the raw text
  }
};

// Does a URL hash point at the holiday menu? "#holiday" always does; otherwise
// every word of the hash must be a word of the menu's name, so "#thanksgiving"
// opens "Thanksgiving Pre-Order 2026" and keeps working next year.
export function hashOpensHoliday(hash: string, holidayName: string) {
  const want = menuSlug(decodeHash(hash));
  if (!want) return false;
  if (want === "holiday") return true;
  const words = menuSlug(holidayName).split("-");
  return want.split("-").every((word) => words.includes(word));
}

// /menu#pizza (where /pizza redirects) opens the Pizza tab
export const hashOpensPizza = (hash: string) =>
  menuSlug(decodeHash(hash)) === "pizza";

// The tab a hash points at, if that tab is showing
function tabForHash(
  hash: string,
  tabs: TabId[],
  holidayName: string | undefined
): TabId | null {
  if (tabs.includes("pizza") && hashOpensPizza(hash)) return "pizza";
  if (holidayName && hashOpensHoliday(hash, holidayName)) return "holiday";
  return null;
}

export default function MenuTabs({
  handleCreateHolidayOrder,
  handleCreateRegularOrder,
  holidayMenu,
  holidayOrder,
  isEditingOrder,
  regularMenu,
  regularOrder,
  setIsEditingOrder,
  user,
  initialTab,
  pizza,
}: MenuTabsProps) {
  // ?tab=email (the unsubscribe and email-preferences links) wins over the
  // menus, the same as it does in Layout when there is only one menu.
  const [showEmailSettings, setShowEmailSettings] = useState(
    initialTab === "email"
  );
  const holidayName = holidayMenu?.name;
  const tabs: TabId[] = [
    ...(regularMenu ? (["regular"] as const) : []),
    ...(holidayMenu ? (["holiday"] as const) : []),
    ...(pizza ? (["pizza"] as const) : []),
  ];
  const tabsKey = tabs.join(",");
  // /menu#thanksgiving (or #holiday) lands on the holiday tab, #pizza on pizza
  const [chosen, setChosen] = useState<TabId>(
    () => tabForHash(location.hash, tabs, holidayName) ?? tabs[0]
  );
  // a tab that went away (the pizza menu failed to load) falls back to the first
  const active = tabs.includes(chosen) ? chosen : tabs[0];

  // Keep the address bar in step with the open tab, so copying the URL
  // shares the menu you're looking at. replaceState: no extra history entry.
  const selectTab = (tab: TabId) => {
    setChosen(tab);
    const hash =
      tab === "holiday" && holidayName
        ? `#${menuSlug(holidayName)}`
        : tab === "pizza"
          ? "#pizza"
          : "";
    window.history.replaceState(
      null,
      "",
      location.pathname + location.search + hash
    );
  };

  // The header shows the guest chef's logo while the Pizza tab is open
  const pizzaLogo = pizza?.data.logo;
  const pizzaName = pizza?.data.menu?.name || "Pizza";
  useEffect(() => {
    showHeaderLogo(
      active === "pizza" && pizzaLogo
        ? { src: pizzaLogo, alt: pizzaName }
        : null
    );
  }, [active, pizzaLogo, pizzaName]);

  // A hash typed or followed while the page is open (e.g. the nav link).
  useEffect(() => {
    const showing = tabsKey.split(",") as TabId[];
    const onHashChange = () => {
      const tab = tabForHash(location.hash, showing, holidayName);
      if (tab) {
        setChosen(tab);
      } else if (!location.hash && showing.includes("regular")) {
        setChosen("regular");
      }
    };
    window.addEventListener("hashchange", onHashChange);
    return () => window.removeEventListener("hashchange", onHashChange);
  }, [holidayName, tabsKey]);

  const handleKeyDown = (e: React.KeyboardEvent) => {
    if (tabs.length < 2) return; // one tab: nothing to switch to
    const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
    let next: TabId | undefined;
    if (step) {
      const index = tabs.indexOf(active);
      next = tabs[(index + step + tabs.length) % tabs.length];
    } else if (e.key === "Home") {
      next = tabs[0];
    } else if (e.key === "End") {
      next = tabs[tabs.length - 1];
    }
    if (!next) return;
    e.preventDefault();
    selectTab(next);
    document.getElementById(`tab-${next}`)?.focus();
  };

  if (showEmailSettings && user) {
    return (
      <EmailSettings user={user} onBack={() => setShowEmailSettings(false)} />
    );
  }

  const tabProps = (tab: TabId) => ({
    role: "tab",
    id: `tab-${tab}`,
    "aria-selected": active === tab,
    "aria-controls": `panel-${tab}`,
    tabIndex: active === tab ? 0 : -1,
    $active: active === tab,
    onClick: () => selectTab(tab),
  });

  return (
    <>
      <TabBar
        role="tablist"
        aria-label="menu selection"
        data-whats-new="menu-tabs"
        onKeyDown={handleKeyDown}
      >
        {/* short labels; each tab's full menu name is its heading inside */}
        {regularMenu && (
          <TabButton {...tabProps("regular")} title={regularMenu.name}>
            Weekly
          </TabButton>
        )}
        {holidayMenu && (
          <TabButton {...tabProps("holiday")} title={holidayMenu.name}>
            <span>Holiday</span>
            {holidayMenu.pickupDays.length > 0 && (
              <TabDates>{tabDates(holidayMenu.pickupDays)}</TabDates>
            )}
          </TabButton>
        )}
        {pizza && (
          <TabButton
            {...tabProps("pizza")}
            title={pizza.data.menu?.name}
            data-whats-new="menu-pizza-tab"
          >
            Pizza
          </TabButton>
        )}
      </TabBar>

      {/* the subscriber and credits header, once, above whichever tab is open
          (members and uid links; guests have no user) */}
      {user && (
        <Subscription
          user={user}
          onShowEmailSettings={() => setShowEmailSettings(true)}
        />
      )}

      {/* Every panel stays mounted and the others are hidden, so switching
          tabs keeps each one's cart, comments and price in progress. */}
      {regularMenu && (
        <div
          role="tabpanel"
          id="panel-regular"
          aria-labelledby="tab-regular"
          hidden={active !== "regular"}
        >
          <Layout
            handleCreateOrder={handleCreateRegularOrder}
            isEditingOrder={isEditingOrder}
            menu={regularMenu}
            order={regularOrder}
            setIsEditingOrder={setIsEditingOrder}
            user={user}
            inTabs
          />
          {pizza && (
            <BreadTabCard
              data={pizza.data}
              onOpen={() => {
                selectTab("pizza");
                window.scrollTo(0, 0);
              }}
            />
          )}
        </div>
      )}

      {holidayMenu && (
        <div
          role="tabpanel"
          id="panel-holiday"
          aria-labelledby="tab-holiday"
          hidden={active !== "holiday"}
        >
          <HolidayMenuTab
            handleCreateOrder={handleCreateHolidayOrder}
            menu={holidayMenu}
            order={holidayOrder}
            user={user}
          />
        </div>
      )}

      {pizza && (
        <div
          role="tabpanel"
          id="panel-pizza"
          aria-labelledby="tab-pizza"
          hidden={active !== "pizza"}
        >
          {pizza.panel}
        </div>
      )}
    </>
  );
}

const TabBar = styled.div`
  display: flex;
  gap: 8px;
  margin-bottom: 16px;
`;

const TabButton = styled.button<{ $active: boolean }>`
  flex: 1;
  min-width: 0;
  min-height: 44px;
  padding: 10px 12px;
  background: ${({ $active }) => ($active ? "#352c63" : "transparent")};
  color: ${({ $active }) => ($active ? "white" : "#352c63")};
  border: 1.5px solid #352c63;
  border-radius: 4px;
  font-family: "Raleway", sans-serif;
  font-size: 0.95rem;
  font-weight: 500;
  letter-spacing: 0.03em;
  cursor: pointer;
  transition:
    background 0.15s,
    color 0.15s;
  /* Badge stacks above the name, and the name wraps, so a long menu name
     ("Weekly Menu 11/12 - 11/14") never clips at phone width. */
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 4px;
  text-align: center;
  line-height: 1.25;
  overflow-wrap: anywhere;

  &:hover {
    background: ${({ $active }) =>
      $active ? "#352c63" : "rgba(53, 44, 99, 0.08)"};
  }

  &:focus-visible {
    outline: 2px solid #352c63;
    outline-offset: 2px;
  }
`;

// "12/18, 12/19, 12/23" under "Holiday"
const TabDates = styled.span`
  font-size: 0.8em;
  font-weight: 400;
  letter-spacing: 0;
  opacity: 0.8;
`;
