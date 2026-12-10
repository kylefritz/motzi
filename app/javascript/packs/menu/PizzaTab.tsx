// The Pizza tab on /menu (#489), which replaced the standalone /pizza page
// (#449). /pizza now redirects to /menu#pizza. In order: the menu title and
// pickup schedule (the same Title as the Bread and Holiday tabs), this week's
// pies, the "hot from the oven" note, then ordering time first (see
// pizza/OrderForm). Before the week's menu is emailed it shows the pies and
// when orders open; admins can always order, to test.
import React, { useRef, useState } from "react";

import BakersNote from "./BakersNote";
import { useSettingsContext } from "./Contexts";
import OrderForm from "./pizza/OrderForm";
import Title from "./Title";
import {
  BookedOrders,
  BreadTabCard,
  Confirmation,
  Showcase,
} from "./pizza/Parts";
import { numberWord } from "./pizza/logic";
import * as S from "./pizza/styles";
import type { PlacedPreorder, PreorderResponse } from "../../types/api";

export { BreadTabCard };

type Props = {
  data: PreorderResponse;
  uid?: string;
  // the server's answer after an order, with fresh slots and my orders
  onData: (data: PreorderResponse) => void;
};

export default function PizzaTab({ data, uid, onData }: Props) {
  const { onRefresh } = useSettingsContext();
  const [placed, setPlaced] = useState<PlacedPreorder | null>(null);
  // a new key starts a fresh form for "Place another order"
  const [formKey, setFormKey] = useState(0);
  const top = useRef<HTMLDivElement>(null);
  const menu = data.menu;
  if (!menu) return null;

  const status = menu.orderingStatus;
  const canOrder = status === "open" || menu.adminCanOrder;
  const firstSlotted = data.pickupDays.find(
    (d) => d.slotMinutes && d.slotCapacity
  );

  const scrollUp = () =>
    top.current?.scrollIntoView?.({ behavior: "smooth", block: "start" });

  const handlePlaced = (newData: PreorderResponse) => {
    onData(newData);
    setPlaced(newData.placedOrder);
    if (newData.placedOrder?.paidWith === "credits") {
      onRefresh?.(); // the Bread tab shows the member's credit balance
    }
    scrollUp();
  };

  return (
    <S.Tab ref={top} data-testid="pizza-tab">
      {/* its own heading id: the Bread tab's Title (menu-name) stays mounted */}
      <div>
        <Title
          menu={{ name: menu.name, pickupDays: data.pickupDays }}
          headingId="pizza-menu-name"
        />
      </div>

      {menu.menuNote && <BakersNote note={menu.menuNote} />}

      {placed && (
        <Confirmation
          order={placed}
          onAnother={() => {
            setPlaced(null);
            setFormKey((k) => k + 1);
            scrollUp();
          }}
        />
      )}
      {!placed && <BookedOrders data={data} />}

      <Showcase data={data} />

      {firstSlotted && (
        <S.Callout>
          <strong>Hot from the oven at your time</strong>
          <p>
            Ezra fires {numberWord(firstSlotted.slotCapacity!)}{" "}
            {firstSlotted.slotCapacity === 1 ? "pie" : "pies"} every{" "}
            {numberWord(firstSlotted.slotMinutes!)} minutes, timed to your
            pickup. Please come at your time.
          </p>
        </S.Callout>
      )}

      {status === "opens_with_weekly_menu" && !canOrder && (
        <S.Status data-testid="pizza-status">
          Orders open when this week's menu goes out.
        </S.Status>
      )}
      {status === "closed" && (
        <S.Status data-testid="pizza-status">
          Ordering is closed for this week's pizza.
        </S.Status>
      )}
      {status !== "open" && menu.adminCanOrder && (
        <S.Small $soft>
          Admin preview: you can order even though it isn't open.
        </S.Small>
      )}

      {canOrder && !placed && (
        <OrderForm
          key={formKey}
          data={data}
          uid={uid}
          onPlaced={handlePlaced}
        />
      )}
    </S.Tab>
  );
}
