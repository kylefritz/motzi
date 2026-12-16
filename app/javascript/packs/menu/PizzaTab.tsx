// The Pizza tab on /menu (#489), which replaced the standalone /pizza page
// (#449). /pizza now redirects to /menu#pizza. In order: the menu title and
// pickup schedule (the same Title as the Bread and Holiday tabs) with the
// week's description under it in the purple band, this week's
// pies, the "hot from the oven" note, then ordering time first (see
// pizza/OrderForm). Before the week's menu is emailed it shows the pies and
// when orders open; admins can always order, to test. A booked order can be
// changed (the same form, filled in) or cancelled until its night closes.
import React, { useRef, useState } from "react";
import axios from "axios";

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
import { freeUp, numberWord, slotTime } from "./pizza/logic";
import * as S from "./pizza/styles";
import { reportException } from "../../lib/errorReporter";
import { httpErrorContext } from "../../lib/httpErrorContext";
import type {
  MyPreorder,
  PlacedPreorder,
  PreorderEditRequest,
  PreorderResponse,
} from "../../types/api";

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
  // the booked order being changed, and what happened to the last one
  const [editing, setEditing] = useState<MyPreorder | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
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

  // Tapping a pie up top: down to "1 · Pick your pickup time", with focus
  // there for keyboards and screen readers. Only while the form shows.
  const formShows = canOrder && !placed;
  const pickTime = () => {
    const step = document.getElementById("pizza-step-1");
    step?.scrollIntoView?.({ behavior: "smooth", block: "start" });
    step?.focus({ preventScroll: true });
  };

  const handlePlaced = (newData: PreorderResponse) => {
    onData(newData);
    if (editing) {
      setEditing(null);
      setNotice("Saved your changes. We emailed you the new order.");
    } else {
      setNotice(null);
      setPlaced(newData.placedOrder);
    }
    if (newData.placedOrder?.paidWith === "credits") {
      onRefresh?.(); // the subscriber header shows the credit balance
    }
    scrollUp();
  };

  const startEditing = (order: MyPreorder) => {
    setNotice(null);
    setPlaced(null);
    setEditing(order);
    scrollUp();
  };

  // An empty cart cancels; rejects with the message BookedOrders shows
  const cancelOrder = (order: MyPreorder) => {
    const body: PreorderEditRequest = { ...(uid ? { uid } : {}), cart: [] };
    console.debug("cancelling pizza order", order.id);
    return axios
      .put<PreorderResponse>(`/orders/${order.id}.json`, body)
      .then(({ data: newData }) => {
        console.log("pizza order cancelled", order.id);
        onData(newData);
        setNotice(
          order.paidWith === "credits"
            ? `Order cancelled. Your ${order.credits} credits are back.`
            : "Order cancelled."
        );
        onRefresh?.();
      })
      .catch((err) => {
        const { message } = err.response?.data || {};
        console.error("Couldn't cancel pizza order", err, err.response?.data);
        if (!err.response || err.response.status >= 500) {
          reportException(err, httpErrorContext("cancel_pizza_order", err));
        }
        throw message || `Couldn't cancel your order: ${err.message || err}`;
      });
  };

  return (
    <S.Tab ref={top} data-testid="pizza-tab">
      {/* its own heading id: the Bread tab's Title (menu-name) stays mounted */}
      <S.Band data-testid="pizza-band">
        <Title
          menu={{ name: menu.name, pickupDays: data.pickupDays }}
          headingId="pizza-menu-name"
          variant="band"
          open={menu.inService}
        />
        {/* the week's description sits in the band, under the schedule
            (Maya & Russell, #611) */}
        {menu.menuNote && (
          <S.BandNote
            data-testid="pizza-note"
            data-whats-new="pizza-note-in-band"
          >
            <BakersNote note={menu.menuNote} />
          </S.BandNote>
        )}
      </S.Band>

      {/* ordering during service: the chef's note (menus.service_note) */}
      {menu.inService && (
        <S.Callout
          data-testid="pizza-service-note"
          data-whats-new="pizza-service-ordering"
        >
          <strong>We're cooking now, and still taking orders</strong>
          {menu.serviceNote && <p>{menu.serviceNote}</p>}
        </S.Callout>
      )}

      {placed && (
        <Confirmation
          order={placed}
          onAnother={() => {
            setPlaced(null);
            setFormKey((k) => k + 1);
            scrollUp();
          }}
          onChange={() => {
            const order = data.myOrders.find((o) => o.id === placed.id);
            if (order) startEditing(order);
          }}
        />
      )}
      {!placed && !editing && (
        <BookedOrders
          data={data}
          notice={notice}
          onEdit={startEditing}
          onCancel={cancelOrder}
        />
      )}
      {editing && (
        <S.Status data-testid="pizza-editing">
          Changing your order. Save when you're done
          {editing.editableUntil
            ? ` (by ${slotTime(editing.editableUntil)})`
            : ""}
          .
        </S.Status>
      )}

      {/* while editing, the form comes right after the heading */}
      {!editing && (
        <Showcase data={data} onPick={formShows ? pickTime : undefined} />
      )}

      {firstSlotted && !editing && (
        <S.Callout>
          <strong>Hot from the oven at your time</strong>
          <p>
            We bake {numberWord(firstSlotted.slotCapacity!)}{" "}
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
      {/* closed: Title's "Ordering is closed for this menu" box says it */}
      {status !== "open" && menu.adminCanOrder && (
        <S.Small $soft>
          Staff preview: you can order even though it isn't open.
        </S.Small>
      )}

      {editing ? (
        <OrderForm
          key={`edit-${editing.id}`}
          data={freeUp(data, editing)}
          uid={uid}
          editing={editing}
          onPlaced={handlePlaced}
          onStopEditing={() => {
            setEditing(null);
            scrollUp();
          }}
        />
      ) : (
        formShows && (
          <OrderForm
            key={formKey}
            data={data}
            uid={uid}
            onPlaced={handlePlaced}
          />
        )
      )}
    </S.Tab>
  );
}
