// Ordering on the Pizza tab (#489), time first: 1 · pick a pickup time,
// 2 · pick pies (as many as the time has room for) and their toppings,
// 3 · pay with credits or a card. One order is one time; feeding more people
// is a second order for another time.
import React, { useState } from "react";
import axios from "axios";
import { formatMoney } from "accounting";

import Account from "../Account";
import Payment from "../../buy/Payment";
import { isPending, isRequiresAction } from "../../buy/Card";
import { parse, shortTime } from "../../../lib/dates";
import { reportException } from "../../../lib/errorReporter";
import { httpErrorContext } from "../../../lib/httpErrorContext";
import type {
  MarketplaceOrderRequest,
  PaymentSubmission,
  PreorderResponse,
} from "../../../types/api";
import {
  capReason,
  chipState,
  dayWindow,
  numberWord,
  orderTotals,
  type PayWith,
  type Pie,
  shortDay,
  slotLabel,
  slotRoom,
  slotTime,
} from "./logic";
import { SlotDots, SlotKey } from "./Parts";
import * as S from "./styles";

type AccountInfo = Pick<
  MarketplaceOrderRequest,
  "email" | "firstName" | "lastName" | "phone" | "mailingList"
>;

type Props = {
  data: PreorderResponse;
  uid?: string;
  onPlaced: (data: PreorderResponse) => void;
};

export default function OrderForm({ data, uid, onPlaced }: Props) {
  const menu = data.menu!;
  const { items, modifiers, member, pickupDays } = data;
  const admin = menu.adminCanOrder;
  const maxPerOrder = menu.maxPerOrder;

  const dayOpen = (d: (typeof pickupDays)[number]) =>
    admin || !d.orderingClosed;
  const [dayId, setDayId] = useState<number | undefined>(
    () => (pickupDays.find(dayOpen) ?? pickupDays[0])?.id
  );
  const [slotAt, setSlotAt] = useState<string | null>(null);
  const [pies, setPies] = useState<Pie[]>([]);
  const [nextKey, setNextKey] = useState(1);
  const canUseCredits = !!member?.canPayWithCredits;
  const [payWith, setPayWith] = useState<PayWith>(
    canUseCredits && member!.credits > 0 ? "credits" : "card"
  );
  const [comments, setComments] = useState("");
  const [account, setAccount] = useState<AccountInfo>({
    firstName: "",
    lastName: "",
    email: "",
    phone: "",
    mailingList: false,
  });
  const [phone, setPhone] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const day = pickupDays.find((d) => d.id === dayId);
  const slots = day && dayOpen(day) ? day.slots : [];
  const chosen = slots.find((s) => s.at === slotAt && s.remaining > 0) ?? null;
  const room = chosen ? slotRoom(chosen, maxPerOrder) : 0;
  const perOrder = maxPerOrder ?? day?.slotCapacity ?? 2;
  const { dollars: total, credits } = orderTotals(pies, items, modifiers);
  const memberCredits = member?.credits ?? 0;
  // a pizza without a credit price can only be paid for by card
  const payingCredits =
    canUseCredits && payWith === "credits" && credits !== null;
  const timeLabel =
    day && chosen ? `${shortDay(day.pickupAt)} ${slotTime(chosen)}` : "";
  const needsPhone = member ? !member.hasPhone : false;

  const chooseDay = (id: number) => {
    setDayId(id);
    setSlotAt(null);
    setPies([]);
  };
  // a time with less room drops the pies past it
  const chooseSlot = (at: string) => {
    const slot = slots.find((s) => s.at === at);
    if (!slot) return;
    setSlotAt(at);
    setPies(pies.slice(0, slotRoom(slot, maxPerOrder)));
  };
  const addPie = (itemId: number) => {
    if (pies.length >= room) return;
    setPies([...pies, { key: nextKey, itemId, modifierIds: [] }]);
    setNextKey(nextKey + 1);
  };
  const removePie = (itemId: number) => {
    const last = [...pies].reverse().find((p) => p.itemId === itemId);
    if (last) setPies(pies.filter((p) => p.key !== last.key));
  };
  const toggleTopping = (pie: Pie, modifierId: number) =>
    setPies(
      pies.map((p) =>
        p.key !== pie.key
          ? p
          : {
              ...p,
              modifierIds: p.modifierIds.includes(modifierId)
                ? p.modifierIds.filter((id) => id !== modifierId)
                : [...p.modifierIds, modifierId],
            }
      )
    );

  // What's missing before the form can go; shown instead of posting
  const formProblem = (): string | null => {
    if (!member) {
      const { firstName, lastName, email } = account;
      if (!firstName.trim() || !lastName.trim()) return "Enter your name";
      if (!/\S+@\S+\.\S+/.test(email)) return "Enter your email";
      if (!account.phone.trim())
        return "Enter a phone number so we can reach you about your order";
    } else if (needsPhone && !phone.trim()) {
      return "Enter a phone number so we can reach you about your order";
    }
    return null;
  };
  const canPay = () => {
    const problem = formProblem();
    setError(problem);
    return !problem;
  };

  const send = (payment: PaymentSubmission) => {
    if (!day || !chosen) return Promise.resolve(undefined);
    setSubmitting(true);
    setError(null);
    const order = {
      ...(member ? {} : account),
      ...(needsPhone ? { phone } : {}),
      ...(payingCredits
        ? { payWith: "credits" }
        : { ...payment, price: total }),
      ...(uid ? { uid } : {}),
      menuId: menu.id,
      pickupSlotAt: chosen.at,
      comments: comments.trim() || null,
      cart: pies.map((p) => ({
        itemId: p.itemId,
        quantity: 1,
        pickupDayId: day.id,
        modifierIds: p.modifierIds,
      })),
    };
    console.debug("placing pizza order", order);
    return axios
      .post("/orders.json", order)
      .then(({ data: newData }) => {
        if (isRequiresAction(newData) || isPending(newData)) {
          return newData; // Card finishes 3D Secure or says it's processing
        }
        console.log("pizza order placed", newData);
        onPlaced(newData as PreorderResponse);
        return newData;
      })
      .catch((err) => {
        const { message } = err.response?.data || {};
        console.error("Couldn't place pizza order", err, err.response?.data);
        reportException(err, httpErrorContext("create_pizza_order", err));
        if (payment.paymentIntentId) {
          throw err; // Card retries it; the customer has already paid
        }
        setError(`Couldn't place your order: ${message || err.message || err}`);
      })
      .finally(() => setSubmitting(false));
  };

  const placeWithCredits = () => {
    if (canPay()) send({});
  };

  const blockedText = !chosen
    ? "Pick a time"
    : pies.length === 0
      ? "Pick your pies"
      : null;
  const shortOfCredits = payingCredits && (credits ?? 0) > memberCredits;
  // spots per time, drawn as circles on each time (empty open, filled booked)
  const capacity = day?.slotCapacity ?? null;
  const allFull = slots.length > 0 && slots.every((s) => s.remaining < 1);

  return (
    <>
      <S.Section aria-labelledby="pizza-step-1">
        <S.Title id="pizza-step-1">1 · Pick your pickup time</S.Title>
        {pickupDays.length > 1 && (
          <S.Chips role="radiogroup" aria-label="Pickup day">
            {pickupDays.map((d) => (
              <S.Chip
                key={d.id}
                type="button"
                role="radio"
                aria-checked={d.id === dayId}
                $on={d.id === dayId}
                $dashed={!dayOpen(d)}
                disabled={!dayOpen(d)}
                onClick={() => chooseDay(d.id)}
              >
                <span className="name">
                  {parse(d.pickupAt).toFormat("cccc")}
                </span>
                <span className="sub">
                  {dayOpen(d) ? dayWindow(d) : "Closed"}
                </span>
              </S.Chip>
            ))}
          </S.Chips>
        )}
        {day && (
          <S.Small $soft>
            {pickupDays.length === 1 &&
              `${parse(day.pickupAt).toFormat("cccc")}, ${dayWindow(day)}. `}
            {dayOpen(day)
              ? `Order by ${parse(day.orderDeadlineAt).toFormat("ccc, LLL d")} at ${shortTime(parse(day.orderDeadlineAt))}.`
              : "Ordering for this day is closed."}
          </S.Small>
        )}
        {slots.length > 0 && (
          <S.Chips $columns={3} role="radiogroup" aria-label="Pickup time">
            {slots.map((s) => {
              const full = s.remaining < 1;
              const on = s.at === chosen?.at;
              return (
                <S.Chip
                  key={s.at}
                  type="button"
                  role="radio"
                  aria-checked={on}
                  $on={on}
                  $dashed={full}
                  disabled={full}
                  onClick={() => chooseSlot(s.at)}
                  data-testid={`slot-${s.at}`}
                  aria-label={slotLabel(s, capacity)}
                >
                  <span className="name">{slotTime(s)}</span>
                  {capacity ? (
                    <SlotDots
                      capacity={capacity}
                      booked={capacity - s.remaining}
                    />
                  ) : (
                    full && <span className="sub">Full</span>
                  )}
                </S.Chip>
              );
            })}
          </S.Chips>
        )}
        {allFull && (
          <S.Small data-testid="pizza-all-full">
            Every time is full. Place an order for another day, or walk up!
          </S.Small>
        )}
        {capacity && slots.length > 0 && !allFull ? <SlotKey /> : null}
      </S.Section>

      <S.Section aria-labelledby="pizza-step-2">
        <S.Title id="pizza-step-2" $muted={!chosen}>
          2 · Pick your pies
        </S.Title>
        {!chosen ? (
          <S.Small $soft data-testid="pizza-pies-locked">
            Pick a time first. Then choose up to {numberWord(perOrder)} pies for
            it.
          </S.Small>
        ) : (
          <>
            <S.Small data-testid="pizza-room">
              {room === 1
                ? `${timeLabel} fits 1 pie.`
                : `${timeLabel} fits up to ${room} pies.`}
            </S.Small>
            {items.map((item) => {
              const mine = pies.filter((p) => p.itemId === item.id);
              const atCap = pies.length >= room;
              const reason = capReason(room, chosen, maxPerOrder);
              const itemToppings = modifiers.filter((m) =>
                item.modifierIds.includes(m.id)
              );
              return (
                <S.PieRow key={item.id} data-testid={`pizza-${item.id}`}>
                  <div className="head">
                    <span className="name">{item.name}</span>
                    {item.available ? (
                      <S.Stepper role="group" aria-label={item.name}>
                        <button
                          type="button"
                          aria-label={`One less ${item.name}`}
                          disabled={mine.length === 0}
                          onClick={() => removePie(item.id)}
                        >
                          −
                        </button>
                        <output aria-live="polite">{mine.length}</output>
                        <button
                          type="button"
                          aria-label={`One more ${item.name}`}
                          title={atCap ? reason : undefined}
                          disabled={atCap}
                          onClick={() => addPie(item.id)}
                        >
                          +
                        </button>
                      </S.Stepper>
                    ) : (
                      <S.Stamp>Sold out</S.Stamp>
                    )}
                  </div>
                  {itemToppings.length > 0 &&
                    mine.map((pie, i) => (
                      <S.PieToppings key={pie.key} data-testid="pie-toppings">
                        <span className="label">
                          {mine.length > 1
                            ? `Toppings for pie ${i + 1}`
                            : "Toppings (optional)"}
                        </span>
                        <S.Chips>
                          {itemToppings.map((m) => {
                            const chip = chipState(m, pie, pies, day!.id);
                            return (
                              <S.Chip
                                key={m.id}
                                type="button"
                                aria-pressed={chip.on}
                                $on={chip.on}
                                $dashed={chip.crossedOut}
                                $crossed={chip.crossedOut}
                                disabled={chip.disabled}
                                onClick={() => toggleTopping(pie, m.id)}
                              >
                                <span className="name">{m.name}</span>
                                <span
                                  className={`sub${chip.warn ? " warn" : ""}`}
                                >
                                  {chip.sub}
                                </span>
                              </S.Chip>
                            );
                          })}
                        </S.Chips>
                      </S.PieToppings>
                    ))}
                </S.PieRow>
              );
            })}
            {pies.length > 0 && pies.length >= room && (
              <S.Small $soft data-testid="pizza-cap">
                {capReason(room, chosen, maxPerOrder)}.
              </S.Small>
            )}
            <S.Small $soft>
              Feeding more than {numberWord(perOrder)}? Place a second order for
              another time.
            </S.Small>
          </>
        )}
      </S.Section>

      <S.Section aria-labelledby="pizza-step-3">
        <S.Title id="pizza-step-3" $muted={!pies.length}>
          3 · Pay
        </S.Title>
        {canUseCredits && (
          <S.PayOptions role="radiogroup" aria-label="Pay with">
            <S.PayOption
              type="button"
              role="radio"
              aria-checked={payingCredits}
              $on={payingCredits}
              disabled={credits === null}
              onClick={() => setPayWith("credits")}
            >
              <span className="amount">{credits ?? 0} credits</span>
              <span className="sub">You have {memberCredits}</span>
            </S.PayOption>
            <S.PayOption
              type="button"
              role="radio"
              aria-checked={!payingCredits}
              $on={!payingCredits}
              onClick={() => setPayWith("card")}
            >
              <span className="amount">{formatMoney(total)}</span>
              <span className="sub">Card, Apple Pay or Google Pay</span>
            </S.PayOption>
          </S.PayOptions>
        )}
        <S.Field>
          Note for Ezra
          <textarea
            className="form-control"
            rows={2}
            value={comments}
            onChange={(e) => setComments(e.target.value)}
          />
          <small>Allergies, or leave off the basil.</small>
        </S.Field>
        {!member && <Account onChange={setAccount} />}
        {needsPhone && (
          <S.Field>
            Phone
            <input
              type="tel"
              className="form-control"
              value={phone}
              onChange={(e) => setPhone(e.target.value)}
            />
            <small>So Ezra can reach you about your pie.</small>
          </S.Field>
        )}
      </S.Section>

      <S.Bar data-testid="pizza-bar">
        <div className="summary">
          <span>
            {chosen
              ? `${timeLabel} · ${pies.length} ${pies.length === 1 ? "pie" : "pies"}`
              : "No time picked yet"}
          </span>
          {pies.length > 0 && (
            <span>
              {payingCredits ? `${credits} credits` : formatMoney(total)}
            </span>
          )}
        </div>
        {error && (
          <S.ErrorText role="alert" data-testid="pizza-error">
            {error}
          </S.ErrorText>
        )}
        {blockedText || payingCredits ? (
          <S.ActionButton
            type="button"
            disabled={!!blockedText || shortOfCredits || submitting}
            onClick={placeWithCredits}
          >
            {blockedText ??
              (shortOfCredits
                ? "Not enough credits"
                : submitting
                  ? "Placing..."
                  : "Place order")}
          </S.ActionButton>
        ) : (
          <Payment
            price={total}
            stripeApiKey={window.gon?.stripeApiKey}
            onPay={send}
            canPay={canPay}
            minPrice={total}
            maxPrice={total}
            submitting={submitting}
          />
        )}
      </S.Bar>
    </>
  );
}
