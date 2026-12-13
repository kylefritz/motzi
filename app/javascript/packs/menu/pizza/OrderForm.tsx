// Ordering on the Pizza tab (#489), time first: 1 · pick a pickup time,
// 2 · pick pies (as many as the time has room for) and their toppings,
// 3 · pay with credits or a card. One order is one time; ordering more pies
// is a second order for another time.
//
// With `editing`, the same form changes a booked order instead (#489): it
// starts filled in, its own room and toppings count as free (freeUp), and
// "Save changes" sends the new cart to PUT /orders/:id. Nothing is charged:
// a credit order is repriced in credits, a card order may not cost more
// than was paid.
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
  MyPreorder,
  PaymentSubmission,
  PreorderEditRequest,
  PreorderResponse,
} from "../../../types/api";
import {
  capReason,
  chipState,
  dayWindow,
  editTotal,
  heldOn,
  numberWord,
  openSlots,
  orderTotals,
  type PayWith,
  type Pie,
  piesOf,
  shortDay,
  slotLabel,
  slotRoom,
  slotTime,
} from "./logic";
import { PieDescription, SlotDots, SlotKey } from "./Parts";
import * as S from "./styles";
import useNow from "./useNow";

type AccountInfo = Pick<
  MarketplaceOrderRequest,
  "email" | "firstName" | "lastName" | "phone" | "mailingList"
>;

type Props = {
  data: PreorderResponse;
  uid?: string;
  onPlaced: (data: PreorderResponse) => void;
  // the booked order being changed; data is already freeUp'd for it
  editing?: MyPreorder;
  onStopEditing?: () => void;
};

// The slot that is the order's time (the server's strings can differ in
// format, so compare instants)
const slotFor = (data: PreorderResponse, order: MyPreorder) => {
  const day = data.pickupDays.find((d) => d.id === order.pickupDayId);
  if (!order.pickupSlotAt) return null;
  const at = parse(order.pickupSlotAt).toMillis();
  return day?.slots.find((s) => parse(s.at).toMillis() === at)?.at ?? null;
};

export default function OrderForm({
  data,
  uid,
  onPlaced,
  editing,
  onStopEditing,
}: Props) {
  const menu = data.menu!;
  const { items, modifiers, member, pickupDays } = data;
  const admin = menu.adminCanOrder;
  const maxPerOrder = menu.maxPerOrder;

  const dayOpen = (d: (typeof pickupDays)[number]) =>
    admin || !d.orderingClosed;
  const [dayId, setDayId] = useState<number | undefined>(
    () =>
      editing?.pickupDayId ?? (pickupDays.find(dayOpen) ?? pickupDays[0])?.id
  );
  const [slotAt, setSlotAt] = useState<string | null>(() =>
    editing ? slotFor(data, editing) : null
  );
  const [pies, setPies] = useState<Pie[]>(() =>
    editing ? piesOf(editing) : []
  );
  const [nextKey, setNextKey] = useState(() => pies.length + 1);
  const canUseCredits = !!member?.canPayWithCredits;
  // pizza on the house for this member (users.free_pizza)
  const freePizza = !!member?.freePizza;
  const [payWith, setPayWith] = useState<PayWith>(() =>
    editing
      ? editing.paidWith
      : freePizza
        ? "comp"
        : canUseCredits && member!.credits > 0
          ? "credits"
          : "card"
  );
  const [comments, setComments] = useState(editing?.comments ?? "");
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
  // during service times close one by one, so check every 15 seconds
  const now = useNow(!!day?.inService, 15_000);
  const slots =
    day && dayOpen(day)
      ? openSlots(day, now, { admin, keep: editing?.pickupSlotAt ?? null })
      : [];
  const chosen = slots.find((s) => s.at === slotAt && s.remaining > 0) ?? null;
  const room = chosen ? slotRoom(chosen, maxPerOrder) : 0;
  const perOrder = maxPerOrder ?? day?.slotCapacity ?? 2;
  const totals = orderTotals(pies, items, modifiers);
  const { credits } = totals;
  // a card edit prices the pies it already had at what was paid for them
  const total =
    editing?.paidWith === "card"
      ? editTotal(pies, items, modifiers, editing.items)
      : totals.dollars;
  // an edit spends the credits the order already holds too
  const heldCredits = editing?.paidWith === "credits" ? editing.credits : 0;
  const memberCredits = (member?.credits ?? 0) + heldCredits;
  // a pizza without a credit price can only be paid for by card
  const payingCredits = editing
    ? editing.paidWith === "credits"
    : canUseCredits && payWith === "credits" && credits !== null;
  const payingComp = editing
    ? editing.paidWith === "comp"
    : freePizza && payWith === "comp";
  // A comp link (CompLink) comes off a card order first: all of it it can,
  // and the card pays the rest (nothing, when it covers the pies)
  const compBalance = member?.compBalance ?? 0;
  const compApplied =
    !editing && !payingComp && !payingCredits && compBalance > 0
      ? Math.round(Math.min(compBalance, total) * 100) / 100
      : 0;
  const cardTotal = Math.round((total - compApplied) * 100) / 100;
  // a card order can't go above what was paid (a comp link's dollars count)
  const paid =
    editing?.stripeChargeAmount != null
      ? editing.stripeChargeAmount + (editing.compAmount ?? 0)
      : null;
  const overPaid =
    !!editing && editing.paidWith === "card" && paid !== null && total > paid;
  const timeLabel =
    day && chosen ? `${shortDay(day.pickupAt)} ${slotTime(chosen)}` : "";
  const needsPhone = member ? !member.hasPhone : false;
  // what an edit may keep of pizzas and toppings switched off since
  const held = heldOn(editing, dayId);

  const chooseDay = (id: number) => {
    setDayId(id);
    setSlotAt(null);
    if (!editing) setPies([]); // an edit keeps its pies for the new time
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
      ...(payingComp
        ? { payWith: "comp" }
        : payingCredits
          ? { payWith: "credits" }
          : {
              ...payment,
              price: cardTotal,
              ...(compApplied > 0 ? { useComp: true, compApplied } : {}),
            }),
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

  const save = () => {
    if (!editing || !day || !chosen) return;
    setSubmitting(true);
    setError(null);
    const changes: PreorderEditRequest = {
      ...(uid ? { uid } : {}),
      pickupSlotAt: chosen.at,
      comments: comments.trim() || null,
      cart: pies.map((p) => ({
        itemId: p.itemId,
        quantity: 1,
        pickupDayId: day.id,
        modifierIds: p.modifierIds,
      })),
    };
    console.debug("changing pizza order", editing.id, changes);
    axios
      .put(`/orders/${editing.id}.json`, changes)
      .then(({ data: newData }) => {
        console.log("pizza order changed", newData);
        onPlaced(newData as PreorderResponse);
      })
      .catch((err) => {
        const { message } = err.response?.data || {};
        console.error("Couldn't change pizza order", err, err.response?.data);
        if (!err.response || err.response.status >= 500) {
          reportException(err, httpErrorContext("edit_pizza_order", err));
        }
        setError(
          message || `Couldn't save your changes: ${err.message || err}`
        );
      })
      .finally(() => setSubmitting(false));
  };

  const blockedText = !chosen
    ? "Pick a time"
    : pies.length === 0
      ? "Pick your pies"
      : null;
  const shortOfCredits = payingCredits && (credits ?? 0) > memberCredits;
  // "Save changes (1 more)". Same price says nothing: "(no change)" read as
  // if a new time or note weren't a change.
  const creditChange = (() => {
    if (!editing || !payingCredits || credits === null) return "";
    const diff = credits - heldCredits;
    if (diff === 0) return "";
    return diff > 0 ? ` (${diff} more)` : ` (${-diff} back to you)`;
  })();
  // spots per time, drawn as circles on each time (empty open, filled booked)
  const capacity = day?.slotCapacity ?? null;
  const allFull = slots.length > 0 && slots.every((s) => s.remaining < 1);

  return (
    <S.Steps>
      <S.Section aria-labelledby="pizza-step-1">
        {/* focusable so tapping a pie up top can bring you here */}
        <S.Title id="pizza-step-1" tabIndex={-1}>
          1 · Pick your pickup time
        </S.Title>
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
            {!dayOpen(day)
              ? "Ordering for this day is closed."
              : day.inService
                ? `We're cooking now. Pick a time at least ${menu.serviceCutoffMinutes} minutes away.`
                : `Order by ${parse(day.orderDeadlineAt).toFormat("ccc, LLL d")} at ${shortTime(parse(day.orderDeadlineAt))}.`}
          </S.Small>
        )}
        {day && dayOpen(day) && day.inService && slots.length === 0 && (
          <S.Small data-testid="pizza-service-no-times">
            No more times can be booked online tonight. Walk up and we'll do our
            best!
          </S.Small>
        )}
        {/* the key goes above the times, so you know the dots first */}
        {capacity && slots.length > 0 && !allFull ? <SlotKey /> : null}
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
      </S.Section>

      <S.Section aria-labelledby="pizza-step-2" data-whats-new="pizza-pies">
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
              // switched off since the order was placed: it may keep its pies
              const keep = item.available ? 0 : (held.items.get(item.id) ?? 0);
              const outOfIt = !item.available && mine.length >= keep;
              const atCap = pies.length >= room || outOfIt;
              const reason = outOfIt
                ? "Out tonight"
                : capReason(room, chosen, maxPerOrder);
              const itemToppings = modifiers.filter((m) =>
                item.modifierIds.includes(m.id)
              );
              return (
                <S.PieRow key={item.id} data-testid={`pizza-${item.id}`}>
                  <div className="head">
                    <span className="name">{item.name}</span>
                    {item.available || keep > 0 || mine.length > 0 ? (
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
                  {item.description && (
                    <PieDescription text={item.description} />
                  )}
                  {!item.available && (keep > 0 || mine.length > 0) && (
                    <S.Small $soft data-testid="pizza-out-tonight">
                      {keep > 0
                        ? `Out tonight. You can keep the ${keep} on your order.`
                        : "Out tonight. Please remove it."}
                    </S.Small>
                  )}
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
                            const chip = chipState(
                              m,
                              pie,
                              pies,
                              day!.id,
                              held.toppings.get(m.id) ?? 0
                            );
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
              Ordering more than {numberWord(perOrder)}{" "}
              {perOrder === 1 ? "pie" : "pies"}? Place a second order for
              another time.
            </S.Small>
          </>
        )}
      </S.Section>

      <S.Section aria-labelledby="pizza-step-3" data-whats-new="pizza-pay">
        <S.Title id="pizza-step-3" $muted={!pies.length}>
          {editing ? "3 · Your note" : "3 · Pay"}
        </S.Title>
        {editing && editing.paidWith === "card" && (
          <S.Small $soft data-testid="pizza-card-edit-note">
            Card orders can be changed as long as the total doesn't go up. You
            paid {formatMoney(paid ?? 0)}.
          </S.Small>
        )}
        {editing && editing.paidWith === "comp" && (
          <S.Small $soft>On the house. Change it however you like.</S.Small>
        )}
        {editing && editing.paidWith === "credits" && (
          <S.Small $soft>
            Paid with credits. Changes take or give back the difference.
          </S.Small>
        )}
        {!editing && (canUseCredits || freePizza) && (
          <S.PayOptions role="radiogroup" aria-label="Pay with">
            {freePizza && (
              <S.PayOption
                type="button"
                role="radio"
                aria-checked={payingComp}
                $on={payingComp}
                onClick={() => setPayWith("comp")}
                data-testid="pizza-pay-comp"
              >
                <span className="amount">On the house</span>
                <span className="sub">Nothing to pay</span>
              </S.PayOption>
            )}
            {canUseCredits && (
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
            )}
            <S.PayOption
              type="button"
              role="radio"
              aria-checked={!payingCredits && !payingComp}
              $on={!payingCredits && !payingComp}
              onClick={() => setPayWith("card")}
            >
              <span className="amount">{formatMoney(cardTotal)}</span>
              <span className="sub">
                {compApplied > 0
                  ? `After your ${formatMoney(compApplied)} comp`
                  : "Card, Apple Pay or Google Pay"}
              </span>
            </S.PayOption>
          </S.PayOptions>
        )}
        {compApplied > 0 && !(canUseCredits || freePizza) && (
          <S.Small
            data-testid="pizza-comp-applied"
            data-whats-new="comp-link-checkout"
          >
            {formatMoney(compApplied)} from your comp
            {cardTotal > 0
              ? `, ${formatMoney(cardTotal)} on your card.`
              : ". Nothing on your card."}
            {compBalance > compApplied &&
              ` ${formatMoney(compBalance - compApplied)} left for next time.`}
          </S.Small>
        )}
        <S.Field>
          Note for us
          <textarea
            className="form-control"
            rows={2}
            placeholder="e.g. allergies"
            value={comments}
            onChange={(e) => setComments(e.target.value)}
          />
        </S.Field>
        {!member && !editing && <Account onChange={setAccount} />}
        {needsPhone && !editing && (
          <S.Field>
            Phone
            <input
              type="tel"
              className="form-control"
              value={phone}
              onChange={(e) => setPhone(e.target.value)}
            />
            <small>So we can reach you about your pie.</small>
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
              {payingComp
                ? "On the house"
                : payingCredits
                  ? `${credits} credits`
                  : formatMoney(editing ? total : cardTotal)}
            </span>
          )}
        </div>
        {error && (
          <S.ErrorText role="alert" data-testid="pizza-error">
            {error}
          </S.ErrorText>
        )}
        {overPaid && !error && (
          <S.ErrorText role="alert" data-testid="pizza-over-paid">
            This would cost more than you paid. Email us at {data.contactEmail}{" "}
            to add to a card order.
          </S.ErrorText>
        )}
        {editing ? (
          <>
            <S.ActionButton
              type="button"
              disabled={
                !!blockedText || shortOfCredits || overPaid || submitting
              }
              onClick={save}
            >
              {blockedText ??
                (shortOfCredits
                  ? "Not enough credits"
                  : overPaid
                    ? "Costs more than you paid"
                    : submitting
                      ? "Saving..."
                      : `Save changes${creditChange}`)}
            </S.ActionButton>
            <S.SecondaryButton
              type="button"
              onClick={onStopEditing}
              disabled={submitting}
            >
              Keep my order as is
            </S.SecondaryButton>
          </>
        ) : blockedText ||
          payingCredits ||
          payingComp ||
          (compApplied > 0 && cardTotal === 0) ? (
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
            price={cardTotal}
            stripeApiKey={window.gon?.stripeApiKey}
            onPay={send}
            canPay={canPay}
            minPrice={cardTotal}
            maxPrice={cardTotal}
            submitting={submitting}
          />
        )}
      </S.Bar>
    </S.Steps>
  );
}
