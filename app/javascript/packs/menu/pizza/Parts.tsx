// The Pizza tab's read-only pieces (#489): the week's pies, the Bread tab's
// card, the member's booked orders and the confirmation.
import React, { useLayoutEffect, useRef, useState } from "react";
import styled from "styled-components";
import { formatMoney } from "../../../lib/money";

import { parse } from "../../../lib/dates";
import type {
  MyPreorder,
  PlacedPreorder,
  PreorderResponse,
} from "../../../types/api";
import {
  dollars,
  inGrace,
  joinAnd,
  longDay,
  shortDay,
  slotTime,
  timeLeft,
} from "./logic";
import * as S from "./styles";
import useNow from "./useNow";

// One circle per spot at a pickup time: filled is booked, empty is open
// (#489). Decorative; the time chip's aria-label says the same in words.
export function SlotDots({
  capacity,
  booked,
}: {
  capacity: number;
  booked: number;
}) {
  const size = 10;
  const gap = 4;
  return (
    <svg
      className="dots"
      aria-hidden="true"
      data-testid="slot-dots"
      width={capacity * size + (capacity - 1) * gap}
      height={size}
      viewBox={`0 0 ${capacity * size + (capacity - 1) * gap} ${size}`}
    >
      {Array.from({ length: capacity }, (_, i) => (
        <circle
          key={i}
          data-booked={i < booked}
          cx={i * (size + gap) + size / 2}
          cy={size / 2}
          r={size / 2 - 1}
          fill={i < booked ? S.CRUST : "none"}
          stroke={S.CRUST}
          strokeWidth={1.5}
        />
      ))}
    </svg>
  );
}

// The key under the times: ○ open  ● booked
export function SlotKey() {
  return (
    <S.Small $soft data-testid="slot-key">
      <KeyItem>
        <SlotDots capacity={1} booked={0} /> open
      </KeyItem>
      <KeyItem>
        <SlotDots capacity={1} booked={1} /> booked
      </KeyItem>
    </S.Small>
  );
}

const KeyItem = styled.span`
  display: inline-flex;
  align-items: center;
  gap: 6px;
  margin-right: 16px;
`;

// A drawn pie, since there's no photography yet
function PieDrawing({ vegan }: { vegan: boolean }) {
  return (
    <svg viewBox="0 0 120 96" aria-hidden="true">
      <circle cx="60" cy="48" r="46" fill={S.CRUST} />
      <circle cx="60" cy="48" r="37" fill={S.RED} />
      <circle cx="46" cy="36" r="7" fill={S.CREAM} />
      <circle cx="72" cy="56" r="7" fill={S.CREAM} />
      <circle cx="52" cy="64" r="5" fill={S.CREAM} />
      {vegan && <circle cx="74" cy="34" r="4" fill={S.GREEN} />}
    </svg>
  );
}

// A pie's description in the order form: two lines, then "more" to read the
// rest ("less" folds it again). The button shows only when the text runs
// past two lines.
export function PieDescription({ text }: { text: string }) {
  const ref = useRef<HTMLParagraphElement>(null);
  const [open, setOpen] = useState(false);
  const [overflows, setOverflows] = useState(false);
  useLayoutEffect(() => {
    const el = ref.current;
    if (el && !open) setOverflows(el.scrollHeight > el.clientHeight + 1);
  }, [text, open]);

  return (
    <S.Description data-testid="pie-description">
      <S.Clamp ref={ref} $open={open}>
        {text}
      </S.Clamp>
      {(overflows || open) && (
        <S.MoreButton
          type="button"
          aria-expanded={open}
          onClick={() => setOpen((o) => !o)}
        >
          {open ? "less" : "more"}
        </S.MoreButton>
      )}
    </S.Description>
  );
}

// The week's pies. With the order form below (onPick), tapping a pie takes
// you down to step 1, picking a time.
export function Showcase({
  data,
  onPick,
}: {
  data: PreorderResponse;
  onPick?: () => void;
}) {
  const { items, modifiers, member } = data;
  const [first] = items;
  const samePrice =
    first &&
    items.every((i) => i.price === first.price && i.credits === first.credits);
  const priceLine = samePrice
    ? [
        dollars(first.price),
        member?.canPayWithCredits && first.credits > 0
          ? ` or ${first.credits} credits`
          : "",
        " a pie.",
        modifiers.length ? " Toppings extra." : "",
      ].join("")
    : null;

  return (
    <S.Section aria-label="This week's pies" data-testid="pizza-showcase">
      <S.Title>This week's pies</S.Title>
      <S.Showcase>
        {items.map((item) => {
          const inside = (
            <>
              {item.image ? (
                <img src={item.image} alt="" />
              ) : (
                <PieDrawing vegan={item.vegan} />
              )}
              <strong>{item.name}</strong>
              {item.description && <small>{item.description}</small>}
              {item.vegan && <S.Stamp $tone="vegan">Vegan</S.Stamp>}
              {!item.available && <S.Stamp>Sold out</S.Stamp>}
            </>
          );
          return onPick ? (
            <S.ShowcaseCard
              key={item.id}
              as="button"
              type="button"
              $clickable
              onClick={onPick}
            >
              {inside}
            </S.ShowcaseCard>
          ) : (
            <S.ShowcaseCard key={item.id}>{inside}</S.ShowcaseCard>
          );
        })}
      </S.Showcase>
      {priceLine && <S.Small $soft>{priceLine}</S.Small>}
    </S.Section>
  );
}

// "Pizza Mazone is here Thu & Sat": the Bread tab's way to the Pizza tab
export function BreadTabCard({
  data,
  onOpen,
}: {
  data: PreorderResponse;
  onOpen: () => void;
}) {
  const days = joinAnd(data.pickupDays.map((d) => shortDay(d.pickupAt)));
  return (
    <CardLink
      href="#pizza"
      data-testid="pizza-card"
      onClick={(e) => {
        e.preventDefault();
        onOpen();
      }}
    >
      <svg width="56" height="56" viewBox="0 0 56 56" aria-hidden="true">
        <circle cx="28" cy="28" r="26" fill={S.CRUST} />
        <circle cx="28" cy="28" r="20" fill={S.RED} />
        <circle cx="21" cy="22" r="4" fill={S.CREAM} />
        <circle cx="34" cy="31" r="4" fill={S.CREAM} />
        <circle cx="24" cy="36" r="3" fill={S.CREAM} />
      </svg>
      <span className="text">
        <strong>
          {data.menu?.name} is here{days ? ` ${days}` : ""}
        </strong>
        <span>See this week's pies →</span>
      </span>
    </CardLink>
  );
}

const CardLink = styled.a`
  display: flex;
  gap: 14px;
  align-items: center;
  text-decoration: none;
  border: 1.5px solid ${S.CRUST};
  border-radius: 6px;
  padding: 14px;
  margin-top: 24px;
  background: ${S.WHEAT};
  color: ${S.INK};
  font-family: "Raleway", sans-serif;
  &:hover {
    text-decoration: none;
    color: ${S.INK};
  }
  .text {
    display: flex;
    flex-direction: column;
    gap: 2px;
  }
  strong {
    color: ${S.PURPLE};
    font-size: 1.05rem;
  }
  .text > span {
    color: ${S.INK_SOFT};
    font-size: 0.9rem;
  }
`;

// "Thu 6:30p"
const pickupLabel = (iso: string | null) =>
  iso ? `${shortDay(iso)} ${slotTime(iso)}` : "";

// The member's pizza orders on this menu, one per pickup time. Until its
// night closes each can be changed (Edit), and a credit order cancelled,
// after an inline "are you sure" (a card order needs an email: a refund).
export function BookedOrders({
  data,
  notice,
  onEdit,
  onCancel,
}: {
  data: PreorderResponse;
  notice?: string | null;
  onEdit?: (order: MyPreorder) => void;
  // resolves once cancelled; rejects with the message to show
  onCancel?: (order: MyPreorder) => Promise<void>;
}) {
  const [confirming, setConfirming] = useState<number | null>(null);
  const [cancelling, setCancelling] = useState(false);
  const [error, setError] = useState<{ id: number; text: string } | null>(null);
  // an order placed during service counts down its grace period
  // (the server only sends editableUntil while it lasts)
  const now = useNow(data.myOrders.some((o) => !!o.editableUntil));
  if (!data.myOrders.length && !notice) return null;

  const cancel = (order: MyPreorder) => {
    if (!onCancel) return;
    setCancelling(true);
    setError(null);
    onCancel(order)
      .then(() => setConfirming(null))
      .catch((text: string) => setError({ id: order.id, text }))
      .finally(() => setCancelling(false));
  };

  return (
    <S.Booked data-testid="pizza-booked" data-whats-new="pizza-booked">
      {notice && (
        <S.Small role="status" data-testid="pizza-booked-notice">
          <strong>{notice}</strong>
        </S.Small>
      )}
      {data.myOrders.length > 0 && (
        <S.Small>
          <strong>You're booked</strong>
        </S.Small>
      )}
      <ul>
        {data.myOrders.map((order) => {
          // placed during service: changeable only until its grace runs out
          const grace = order.editableUntil;
          const editable = order.editable && (!grace || inGrace(grace, now));
          return (
            <li key={order.id} data-testid={`booked-${order.id}`}>
              {pickupLabel(order.pickupSlotAt)}:{" "}
              {order.items
                .map((l) =>
                  l.quantity > 1 ? `${l.quantity}x ${l.name}` : l.name
                )
                .join(", ")}
              {order.paidWith === "comp"
                ? " · on the house"
                : order.paidWith === "credits"
                  ? ` · ${order.credits} credits`
                  : order.stripeChargeAmount !== null
                    ? ` · ${formatMoney(order.stripeChargeAmount)}`
                    : ""}
              {grace && editable && (
                <S.Small data-testid={`pizza-grace-${order.id}`}>
                  You can change this order until {slotTime(grace)} (
                  {timeLeft(grace, now)} left).
                </S.Small>
              )}
              {grace && !editable && (
                <S.Small $soft data-testid={`pizza-locked-${order.id}`}>
                  Locked in. The kitchen has it.
                </S.Small>
              )}
              {editable && onEdit && confirming !== order.id && (
                <S.BookedActions>
                  <S.TextButton type="button" onClick={() => onEdit(order)}>
                    Edit
                  </S.TextButton>
                  {order.cancellable && onCancel && (
                    <S.TextButton
                      type="button"
                      onClick={() => {
                        setError(null);
                        setConfirming(order.id);
                      }}
                    >
                      Cancel order
                    </S.TextButton>
                  )}
                </S.BookedActions>
              )}
              {confirming === order.id && editable && (
                <S.BookedActions data-testid="pizza-cancel-confirm">
                  <span>
                    Cancel this order?
                    {order.paidWith === "credits" &&
                      ` Your ${order.credits} credits come back.`}
                  </span>
                  <S.SecondaryButton
                    type="button"
                    disabled={cancelling}
                    onClick={() => cancel(order)}
                  >
                    {cancelling ? "Cancelling..." : "Yes, cancel it"}
                  </S.SecondaryButton>
                  <S.TextButton
                    type="button"
                    disabled={cancelling}
                    onClick={() => setConfirming(null)}
                  >
                    Keep it
                  </S.TextButton>
                </S.BookedActions>
              )}
              {editable && !order.cancellable && (
                <S.Small $soft data-testid="pizza-card-cancel-note">
                  To cancel a card order, email us at {data.contactEmail}.
                </S.Small>
              )}
              {error?.id === order.id && (
                <S.ErrorText role="alert">{error.text}</S.ErrorText>
              )}
            </li>
          );
        })}
      </ul>
    </S.Booked>
  );
}

export function Confirmation({
  order,
  onAnother,
  onChange,
}: {
  order: PlacedPreorder;
  onAnother: () => void;
  // placed during service: open it to change while its grace period lasts
  onChange?: () => void;
}) {
  const grace = order.editableUntil;
  const now = useNow(!!grace);
  const canChange = !!grace && inGrace(grace, now);
  return (
    <S.Callout data-testid="pizza-confirmation" role="status">
      <strong>We've got your order!</strong>
      {order.pickupSlotAt && (
        <p>
          Pick up {longDay(order.pickupSlotAt)},{" "}
          {parse(order.pickupSlotAt).toFormat("LLL d")} at{" "}
          <strong>{slotTime(order.pickupSlotAt)}</strong>
        </p>
      )}
      <ul>
        {order.items.map((line, i) => (
          <li key={i}>
            {line.quantity > 1 && `${line.quantity}x `}
            {line.name}
          </li>
        ))}
      </ul>
      {order.comments && <p>Your note: {order.comments}</p>}
      <p>
        {order.paidWith === "comp"
          ? "On the house. Nothing to pay."
          : order.paidWith === "credits"
            ? `Paid with ${order.credits} credits.`
            : order.stripeChargeAmount !== null
              ? `Paid ${formatMoney(order.stripeChargeAmount)} by card.`
              : null}
      </p>
      <p>We emailed a confirmation to {order.email}.</p>
      {canChange && (
        <p data-testid="pizza-confirmation-grace">
          Need to change something? You can until{" "}
          <strong>{slotTime(grace!)}</strong> ({timeLeft(grace!, now)} left).
        </p>
      )}
      <div>
        {canChange && onChange && (
          <S.SecondaryButton type="button" onClick={onChange}>
            Change my order
          </S.SecondaryButton>
        )}{" "}
        <S.SecondaryButton type="button" onClick={onAnother}>
          Place another order
        </S.SecondaryButton>
      </div>
    </S.Callout>
  );
}
