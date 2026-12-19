import React, { useState, useMemo } from "react";

import {
  useDeadlineContext,
  SettingsContext,
  useSettingsContext,
} from "./Contexts";
import Marketplace from "./Marketplace";
import { isPending, isRequiresAction } from "../buy/Card";
import Order from "./Order";
import type {
  Menu as MenuType,
  MenuOrder,
  MenuUser,
  OrderRequest,
  SaveOrder,
  SaveOrderOptions,
} from "../../types/api";

type HolidayMenuTabProps = {
  handleCreateOrder: SaveOrder;
  menu: MenuType;
  order: MenuOrder | null;
  user: MenuUser | null;
};

export default function HolidayMenuTab({
  handleCreateOrder,
  menu,
  order,
  user,
}: HolidayMenuTabProps) {
  const [isEditingOrder, setIsEditingOrder] = useState(false);
  const orderingClosed = useDeadlineContext().allClosed(menu);
  const parentSettings = useSettingsContext();

  // Holiday menus show USD pricing; credits come in at checkout ("Apply
  // credits")
  const holidaySettings = { ...parentSettings, showCredits: false };

  // Every item can be bought in dollars (subscriber items too)
  const marketplaceMenu = useMemo(
    () => ({
      ...menu,
      items: menu.items.map((item) => ({ ...item, marketplace: true })),
    }),
    [menu]
  );

  if (order && !isEditingOrder) {
    // Only the order's owner can change it: a guest who paid with a
    // member's email gets the order back without the member (error_events
    // #4145-#4148: every save was a 401 "not your order")
    const changeable = menu.isCurrent && !orderingClosed;
    const handleEditOrder =
      changeable && user ? () => setIsEditingOrder(true) : null;
    return (
      <SettingsContext.Provider value={holidaySettings}>
        <Order
          {...{
            user,
            order,
            menu,
            onEditOrder: handleEditOrder,
            signInToEdit: changeable && !user,
            showSubscription: false, // MenuTabs shows it above the tabs
          }}
        />
      </SettingsContext.Provider>
    );
  }

  // passes the response on so a card needing 3D Secure can finish paying
  // A member who came in by their email link (?uid=) isn't signed in, so
  // every save names them by uid the way the weekly menu does: spending their
  // credits, changing their order, or checking out with their own email at
  // $0 (pay what you can), which the server otherwise refuses for a member's
  // email (error_events #4157). A guest has no user, so no uid.
  const handleSave = (o: OrderRequest, options?: SaveOrderOptions) =>
    handleCreateOrder(user ? { ...o, uid: user.hashid } : o, options).then(
      (result) => {
        // an edit paying by card stays open while the card finishes 3D
        // Secure or says the payment is processing
        if (!isRequiresAction(result) && !isPending(result)) {
          setIsEditingOrder(false);
        }
        return result;
      }
    );

  // Holiday orders are priced in dollars for everyone (Marketplace); a
  // signed-in member may apply their credits to the subscriber items, and
  // the card pays for the rest
  return (
    <SettingsContext.Provider value={holidaySettings}>
      <Marketplace
        menu={marketplaceMenu}
        onCreateOrder={handleSave}
        editingOrder={order && isEditingOrder ? order : null}
        onStopEditing={() => setIsEditingOrder(false)}
        creditBalance={user?.credits ?? null}
      />
    </SettingsContext.Provider>
  );
}
