import React, { useState } from "react";

import { useDeadlineContext } from "./Contexts";
import Menu from "./Menu";
import Marketplace from "./Marketplace";
import Order from "./Order";
import EmailSettings from "./EmailSettings";
import type {
  Menu as MenuType,
  MenuOrder,
  MenuUser,
  SaveOrder,
} from "../../types/api";

export type LayoutProps = {
  error?: string;
  handleCreateOrder: SaveOrder;
  isEditingOrder: boolean;
  menu: MenuType | null;
  order: MenuOrder | null;
  setIsEditingOrder: React.Dispatch<React.SetStateAction<boolean>>;
  user: MenuUser | null;
  initialTab?: string;
  // inside MenuTabs, which shows the subscriber header itself
  inTabs?: boolean;
};

export default function Layout({
  error,
  handleCreateOrder,
  isEditingOrder,
  menu,
  order,
  setIsEditingOrder,
  user,
  initialTab,
  inTabs = false,
}: LayoutProps) {
  const [showEmailSettings, setShowEmailSettings] = useState(
    initialTab === "email"
  );
  // useContext under the hood — must run before the early returns below so
  // the hook order doesn't change once the menu finishes loading.
  const deadlineContext = useDeadlineContext();

  if (error) {
    return (
      <>
        <h2 className="mt-5">{error}</h2>
        <p className="text-center">Sorry. Maybe try again or try back later?</p>
      </>
    );
  }

  if (!menu) {
    return <h2 className="mt-5">loading...</h2>;
  }

  if (showEmailSettings && user) {
    return (
      <EmailSettings user={user} onBack={() => setShowEmailSettings(false)} />
    );
  }

  const orderingClosed = deadlineContext.allClosed(menu);

  if (order && !isEditingOrder) {
    // only the order's owner can change it (see HolidayMenuTab)
    const changeable = menu.isCurrent && !orderingClosed;
    const handleEditOrder =
      changeable && user ? () => setIsEditingOrder(true) : null;
    return (
      <Order
        {...{
          user,
          order,
          menu,
          onEditOrder: handleEditOrder,
          signInToEdit: changeable && !user,
          showSubscription: !inTabs,
        }}
      />
    );
  }

  // a card order is changed in the card menu, and never charged again
  const editingCardOrder =
    order && isEditingOrder && order.stripeChargeAmount != null;
  if (!user || editingCardOrder) {
    return (
      <Marketplace
        {...{ menu, onCreateOrder: handleCreateOrder }}
        editingOrder={editingCardOrder ? order : null}
        onStopEditing={() => setIsEditingOrder(false)}
      />
    );
  }

  return (
    <Menu
      {...{
        user,
        order,
        menu,
        onCreateOrder: handleCreateOrder,
        onShowEmailSettings: () => setShowEmailSettings(true),
        showSubscription: !inTabs,
      }}
    />
  );
}
