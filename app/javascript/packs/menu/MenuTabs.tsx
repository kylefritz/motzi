import React, { useState, useEffect } from "react";
import styled from "styled-components";

import Layout from "./Layout";
import HolidayMenuTab from "./HolidayMenuTab";
import EmailSettings from "./EmailSettings";
import Subscription from "./Subscription";
import { BreadTabCard } from "./PizzaTab";
import type {
  Menu as MenuType,
  MenuOrder,
  MenuUser,
  MenuOrderRequest,
  MarketplaceOrderRequest,
  PreorderResponse,
} from "../../types/api";

export type TabId = "regular" | "holiday" | "pizza";

type MenuTabsProps = {
  handleCreateHolidayOrder: (
    order: MenuOrderRequest | MarketplaceOrderRequest
  ) => Promise<unknown>;
  handleCreateRegularOrder: (
    order: MenuOrderRequest | MarketplaceOrderRequest
  ) => Promise<unknown>;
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
    active: active === tab,
    onClick: () => selectTab(tab),
  });

  return (
    <>
      <TabBar
        role="tablist"
        aria-label="menu selection"
        onKeyDown={handleKeyDown}
      >
        {regularMenu && (
          <TabButton {...tabProps("regular")}>{regularMenu.name}</TabButton>
        )}
        {holidayMenu && (
          <TabButton {...tabProps("holiday")}>
            <Badge aria-hidden="true">Holiday</Badge>
            <span>{holidayMenu.name}</span>
          </TabButton>
        )}
        {pizza && (
          <TabButton {...tabProps("pizza")}>
            <Badge aria-hidden="true" $pizza>
              Pizza
            </Badge>
            <span>{pizza.data.menu?.name}</span>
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

      {active === "regular" && regularMenu && (
        <div role="tabpanel" id="panel-regular" aria-labelledby="tab-regular">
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

      {active === "holiday" && holidayMenu && (
        <div role="tabpanel" id="panel-holiday" aria-labelledby="tab-holiday">
          <HolidayMenuTab
            handleCreateOrder={handleCreateHolidayOrder}
            menu={holidayMenu}
            order={holidayOrder}
            user={user}
          />
        </div>
      )}

      {/* kept mounted, so switching tabs doesn't lose a pizza order in progress */}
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

const TabButton = styled.button<{ active: boolean }>`
  flex: 1;
  min-width: 0;
  min-height: 44px;
  padding: 10px 12px;
  background: ${({ active }) => (active ? "#352c63" : "transparent")};
  color: ${({ active }) => (active ? "white" : "#352c63")};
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
    background: ${({ active }) =>
      active ? "#352c63" : "rgba(53, 44, 99, 0.08)"};
  }

  &:focus-visible {
    outline: 2px solid #352c63;
    outline-offset: 2px;
  }
`;

// Holiday in red, Pizza in Crust (the design system's pre-order color)
const Badge = styled.span<{ $pizza?: boolean }>`
  flex-shrink: 0;
  font-family: "Oswald", sans-serif;
  font-size: 0.7rem;
  font-weight: 500;
  text-transform: uppercase;
  letter-spacing: 0.1em;
  background: ${({ $pizza }) => ($pizza ? "#b8793a" : "#d5482c")};
  color: white;
  padding: 2px 6px;
  border-radius: 2px;
`;
