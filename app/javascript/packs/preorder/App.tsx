// /pizza (#449): pizza night pre-orders. Pick pizzas and toppings, a pickup
// time, leave a note, pay by card. The server (OrdersController) checks every
// limit again under a lock; what's shown here is only so customers don't
// pick what's gone.
import React, { useEffect, useState } from "react";
import axios from "axios";
import styled from "styled-components";
import { formatMoney } from "accounting";

import Account from "../menu/Account";
import BakersNote from "../menu/BakersNote";
import Payment from "../buy/Payment";
import { isPending, isRequiresAction } from "../buy/Card";
import { parse, shortTime } from "../../lib/dates";
import { reportException } from "../../lib/errorReporter";
import { httpErrorContext } from "../../lib/httpErrorContext";
import type {
  MarketplaceOrderRequest,
  PaymentSubmission,
  PlacedPreorder,
  PreorderCartLine,
  PreorderItem,
  PreorderModifier,
  PreorderPickupDay,
  PreorderResponse,
  PreorderSlot,
} from "../../types/api";

type AccountInfo = Pick<
  MarketplaceOrderRequest,
  "email" | "firstName" | "lastName" | "phone" | "mailingList"
>;

// "Thursday, Dec 10"
const longDay = (iso: string) => parse(iso).toFormat("cccc, LLL d");
// "Tue, Dec 8 at 12p"
const when = (iso: string) =>
  `${parse(iso).toFormat("ccc, LLL d")} at ${shortTime(parse(iso))}`;

export const lineUnitPrice = (
  line: PreorderCartLine,
  items: PreorderItem[],
  modifiers: PreorderModifier[]
) => {
  const item = items.find((i) => i.id === line.itemId);
  const toppings = modifiers.filter((m) => line.modifierIds.includes(m.id));
  return (item?.price ?? 0) + toppings.reduce((sum, m) => sum + m.price, 0);
};

export const lineName = (
  line: PreorderCartLine,
  items: PreorderItem[],
  modifiers: PreorderModifier[]
) => {
  const item = items.find((i) => i.id === line.itemId);
  const names = modifiers
    .filter((m) => line.modifierIds.includes(m.id))
    .map((m) => m.name);
  return names.length
    ? `${item?.name} + ${names.join(", ")}`
    : (item?.name ?? "");
};

export default function App({ menuId }: { menuId?: number }) {
  const [data, setData] = useState<PreorderResponse | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [placed, setPlaced] = useState<PlacedPreorder | null>(null);

  const fetchPreorder = () => {
    axios
      .get<PreorderResponse>("/pizza.json", {
        params: menuId ? { menu_id: menuId } : {},
      })
      .then(({ data: newData }) => setData(newData))
      .catch((err) => {
        console.error("cant load pre-order menu", err);
        reportException(err, httpErrorContext("preorder_fetch", err));
        setError("We can't load the pre-order menu. Please reload the page.");
      });
  };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(fetchPreorder, []);

  if (error) {
    return <p className="text-center my-5">{error}</p>;
  }
  if (!data) {
    return <p className="text-center my-5">Loading...</p>;
  }
  if (placed) {
    return (
      <Confirmation
        order={placed}
        onAnother={() => {
          setPlaced(null);
          window.scrollTo(0, 0);
        }}
      />
    );
  }
  if (!data.menu) {
    return (
      <Card>
        <h2>Pre-orders</h2>
        <p data-testid="no-preorder">
          Nothing to pre-order right now. Check back soon!
        </p>
      </Card>
    );
  }

  return (
    <PreorderForm
      data={data}
      preview={!!menuId}
      onPlaced={(newData) => {
        setData(newData);
        setPlaced(newData.placedOrder);
        window.scrollTo(0, 0);
      }}
    />
  );
}

function Confirmation({
  order,
  onAnother,
}: {
  order: PlacedPreorder;
  onAnother: () => void;
}) {
  return (
    <Card data-testid="preorder-confirmation">
      <Eyebrow>Order confirmed</Eyebrow>
      <h2>We've got your order!</h2>
      {order.pickupSlotAt && (
        <p className="pickup-time">
          Pick up {longDay(order.pickupSlotAt)} at{" "}
          <strong>{shortTime(parse(order.pickupSlotAt))}</strong>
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
      {order.stripeChargeAmount !== null && (
        <p>Charged {formatMoney(order.stripeChargeAmount)}.</p>
      )}
      <p>We emailed a confirmation to {order.email}.</p>
      <SecondaryButton type="button" onClick={onAnother}>
        Place another order
      </SecondaryButton>
    </Card>
  );
}

type FormProps = {
  data: PreorderResponse;
  preview: boolean;
  onPlaced: (data: PreorderResponse) => void;
};

function PreorderForm({ data, preview, onPlaced }: FormProps) {
  const menu = data.menu!;
  const { items, modifiers } = data;
  const pickupDay: PreorderPickupDay | undefined = data.pickupDays[0];
  const maxPerOrder = menu.maxPerOrder ?? Infinity;

  const [cart, setCart] = useState<PreorderCartLine[]>([]);
  const [chosenSlot, setSlot] = useState<string | null>(null);
  const [comments, setComments] = useState("");
  const [account, setAccount] = useState<AccountInfo>({
    firstName: "",
    lastName: "",
    email: "",
    phone: "",
    mailingList: false,
  });
  const [submitting, setSubmitting] = useState(false);

  const slots = pickupDay?.slots ?? [];
  const soldOut = slots.length > 0 && slots.every((s) => s.remaining < 1);
  const closed = menu.orderingClosed || menu.notOpenYet || soldOut;
  const disabled = closed && !preview;

  const count = cart.reduce((sum, line) => sum + line.quantity, 0);
  const total = cart.reduce(
    (sum, line) => sum + lineUnitPrice(line, items, modifiers) * line.quantity,
    0
  );
  const atMax = count >= maxPerOrder;
  // a slot only fits the order if it has room for every pizza in it
  const fits = (s: PreorderSlot) => s.remaining >= Math.max(count, 1);
  // a slot picked before adding a second pizza may no longer fit
  const slot =
    chosenSlot && slots.find((s) => s.at === chosenSlot && fits(s))
      ? chosenSlot
      : null;

  const inCart = (itemId: number) =>
    cart
      .filter((l) => l.itemId === itemId)
      .reduce((sum, l) => sum + l.quantity, 0);
  const toppingInCart = (modifierId: number) =>
    cart
      .filter((l) => l.modifierIds.includes(modifierId))
      .reduce((sum, l) => sum + l.quantity, 0);

  const addLine = (itemId: number, modifierIds: number[]) => {
    if (!pickupDay || atMax) return;
    setCart([
      ...cart,
      { itemId, quantity: 1, pickupDayId: pickupDay.id, modifierIds },
    ]);
  };
  const removeLine = (index: number) =>
    setCart(cart.filter((_, i) => i !== index));

  const blockedText = !cart.length
    ? "Add a pizza"
    : slots.length && !slot
      ? "Pick a pickup time"
      : null;

  const canPay = () => {
    const { firstName, lastName, email, phone } = account;
    if (!firstName.trim() || !lastName.trim()) {
      alert("Enter your name");
      return false;
    }
    if (!/\S+@\S+\.\S+/.test(email)) {
      alert("Enter your email");
      return false;
    }
    if (!phone.trim()) {
      alert("Enter a phone number so we can reach you about your order");
      return false;
    }
    return true;
  };

  const handlePay = (payment: PaymentSubmission) => {
    setSubmitting(true);
    const order = {
      ...account,
      ...payment,
      menuId: menu.id,
      cart,
      pickupSlotAt: slot,
      comments: comments || null,
      price: total,
    };
    return axios
      .post("/orders.json", order)
      .then(({ data: newData }) => {
        if (isRequiresAction(newData) || isPending(newData)) {
          return newData; // Card finishes 3D Secure or says it's processing
        }
        onPlaced(newData as PreorderResponse);
        return newData;
      })
      .catch((err) => {
        const { message } = err.response?.data || {};
        console.error("Couldn't place pre-order", err, err.response?.data);
        reportException(err, httpErrorContext("create_preorder", err));
        if (payment.paymentIntentId) {
          throw err; // Card retries it; the customer has already paid
        }
        window.alert(`Couldn't place your order: ${message || err}`);
      })
      .finally(() => setSubmitting(false));
  };

  return (
    <Card>
      <Eyebrow>Pre-order</Eyebrow>
      <h2 id="menu-name">{menu.name}</h2>
      {pickupDay && (
        <p className="pickup-window">
          {longDay(pickupDay.pickupAt)}, pickup{" "}
          {shortTime(parse(pickupDay.pickupAt))}
          {pickupDay.pickupEndAt &&
            `–${shortTime(parse(pickupDay.pickupEndAt))}`}
        </p>
      )}

      <Status
        menu={menu}
        pickupDay={pickupDay}
        soldOut={soldOut}
        preview={preview}
      />

      {menu.menuNote && <BakersNote note={menu.menuNote} />}

      <SectionHeader>Pizzas</SectionHeader>
      {items.map((item) => (
        <PizzaCard
          key={item.id}
          item={item}
          modifiers={modifiers.filter((m) => item.modifierIds.includes(m.id))}
          itemLeft={(() => {
            const remaining = item.pickupDays[0]?.remaining;
            return remaining === null || remaining === undefined
              ? null
              : remaining - inCart(item.id);
          })()}
          toppingLeft={(m) =>
            m.remaining === null ? null : m.remaining - toppingInCart(m.id)
          }
          disabled={disabled || atMax}
          onAdd={(modifierIds) => addLine(item.id, modifierIds)}
        />
      ))}

      <SectionHeader>Your order</SectionHeader>
      {cart.length === 0 ? (
        <Hint>
          Nothing yet.
          {menu.maxPerOrder
            ? ` Up to ${menu.maxPerOrder} pizzas per order.`
            : ""}
        </Hint>
      ) : (
        <>
          <Lines data-testid="preorder-cart">
            {cart.map((line, i) => (
              <li key={i}>
                <span>{lineName(line, items, modifiers)}</span>
                <span className="price">
                  {formatMoney(lineUnitPrice(line, items, modifiers))}
                </span>
                <LinkButton
                  type="button"
                  onClick={() => removeLine(i)}
                  aria-label={`Remove ${lineName(line, items, modifiers)}`}
                >
                  Remove
                </LinkButton>
              </li>
            ))}
          </Lines>
          {atMax && (
            <Hint data-testid="max-per-order">
              That's the most per order. For more, place another order after
              this one.
            </Hint>
          )}
        </>
      )}

      {slots.length > 0 && (
        <>
          <SectionHeader id="pickup-time-label">Pickup time</SectionHeader>
          <Slots role="radiogroup" aria-labelledby="pickup-time-label">
            {slots.map((s) => {
              const open = fits(s);
              const selected = s.at === slot;
              return (
                <SlotButton
                  key={s.at}
                  type="button"
                  role="radio"
                  aria-checked={selected}
                  selected={selected}
                  disabled={disabled || !open}
                  onClick={() => setSlot(s.at)}
                  data-testid={`slot-${s.at}`}
                >
                  {shortTime(parse(s.at))}
                  <small>
                    {s.remaining < 1 ? "Full" : !open ? "No room" : " "}
                  </small>
                </SlotButton>
              );
            })}
          </Slots>
        </>
      )}

      <SectionHeader>Note</SectionHeader>
      <textarea
        className="form-control mb-3"
        placeholder="Anything we should know? (e.g. light on the sauce, no basil)"
        value={comments}
        onChange={(e) => setComments(e.target.value)}
        disabled={disabled}
        aria-label="Note"
      />

      <Account onChange={setAccount} disabled={disabled} />

      <Total>
        Total <strong>{formatMoney(total)}</strong>
      </Total>
      <Payment
        price={cart.length ? total : null}
        stripeApiKey={window.gon?.stripeApiKey}
        onPay={handlePay}
        canPay={canPay}
        minPrice={total}
        maxPrice={total}
        submitting={submitting}
        disabled={disabled}
        blockedText={blockedText}
      />
    </Card>
  );
}

function Status({
  menu,
  pickupDay,
  soldOut,
  preview,
}: {
  menu: NonNullable<PreorderResponse["menu"]>;
  pickupDay?: PreorderPickupDay;
  soldOut: boolean;
  preview: boolean;
}) {
  let message: React.ReactNode = null;
  if (menu.notOpenYet && menu.opensAt) {
    message = <>Pre-orders open {when(menu.opensAt)}</>;
  } else if (menu.orderingClosed) {
    message = <>Online pre-orders are closed. Walk-ups welcome!</>;
  } else if (soldOut) {
    message = (
      <>
        <Stamp>Sold out</Stamp> Online pre-orders are sold out. Walk-ups
        welcome!
      </>
    );
  } else if (pickupDay) {
    message = <>Order by {when(pickupDay.orderDeadlineAt)}</>;
  }
  return (
    <>
      {message && (
        <StatusLine data-testid="preorder-status">{message}</StatusLine>
      )}
      {preview && (menu.notOpenYet || menu.orderingClosed) && (
        <Hint>Admin preview: you can order even though it isn't open.</Hint>
      )}
    </>
  );
}

function PizzaCard({
  item,
  modifiers,
  itemLeft,
  toppingLeft,
  disabled,
  onAdd,
}: {
  item: PreorderItem;
  modifiers: PreorderModifier[];
  itemLeft: number | null;
  toppingLeft: (m: PreorderModifier) => number | null;
  disabled: boolean;
  onAdd: (modifierIds: number[]) => void;
}) {
  const [chosen, setChosen] = useState<number[]>([]);
  const soldOut = itemLeft !== null && itemLeft < 1;
  const toggle = (id: number) =>
    setChosen(
      chosen.includes(id) ? chosen.filter((c) => c !== id) : [...chosen, id]
    );
  const add = () => {
    onAdd(chosen);
    setChosen([]);
  };

  return (
    <Pizza data-testid={`pizza-${item.id}`}>
      <div className="head">
        <strong>{item.name}</strong>
        <span className="price">{formatMoney(item.price)}</span>
      </div>
      {item.description && <small>{item.description}</small>}
      {soldOut ? (
        <div>
          <Stamp>Sold out</Stamp>
        </div>
      ) : (
        <>
          {modifiers.length > 0 && (
            <Toppings>
              {modifiers.map((m) => {
                const left = toppingLeft(m);
                const gone = left !== null && left < 1;
                return (
                  <label key={m.id} className={gone ? "gone" : ""}>
                    <input
                      type="checkbox"
                      checked={chosen.includes(m.id)}
                      onChange={() => toggle(m.id)}
                      disabled={disabled || gone}
                    />{" "}
                    {m.name}
                    {m.price > 0 && ` +${formatMoney(m.price)}`}
                    {gone ? (
                      <em> sold out</em>
                    ) : (
                      left !== null && left < 5 && <em> {left} left!</em>
                    )}
                  </label>
                );
              })}
            </Toppings>
          )}
          <PrimaryButton type="button" disabled={disabled} onClick={add}>
            Add to order
          </PrimaryButton>
          {itemLeft !== null && itemLeft < 5 && <em> {itemLeft} left!</em>}
        </>
      )}
    </Pizza>
  );
}

// Motzi Design System: one white card on cream, Crust for pre-order
// sections, Oswald for buttons, prices and stamps, 44px tap targets.
const CRUST = "#B8793A";
const PURPLE = "#352C63";
const WHEAT = "#F7E4C6";
const LINE = "#E9DCC6";
const INK_SOFT = "#6B615B";

const Card = styled.div`
  max-width: 680px;
  margin: 0 auto;
  background: white;
  border-radius: 6px;
  padding: 24px 20px;
  font-family: "Raleway", sans-serif;
  font-weight: 400;
  h2 {
    color: ${PURPLE};
    margin-bottom: 4px;
  }
`;

const Eyebrow = styled.div`
  font-family: "Oswald", sans-serif;
  text-transform: uppercase;
  letter-spacing: 0.1em;
  font-size: 0.8rem;
  color: ${CRUST};
`;

const SectionHeader = styled.h5`
  text-transform: uppercase;
  letter-spacing: 0.05em;
  font-size: 0.9rem;
  color: ${PURPLE};
  border-bottom: 1px solid ${LINE};
  padding-bottom: 6px;
  margin: 24px 0 12px;
`;

const Hint = styled.p`
  color: ${INK_SOFT};
  font-size: 0.9rem;
`;

const StatusLine = styled.p`
  border-left: 3px solid ${CRUST};
  background: ${WHEAT};
  padding: 10px 12px;
  border-radius: 2px;
`;

const Stamp = styled.span`
  display: inline-block;
  font-family: "Oswald", sans-serif;
  text-transform: uppercase;
  letter-spacing: 0.05rem;
  color: #d5482c;
  border: 2px solid #d5482c;
  padding: 0 6px;
  transform: rotate(-6deg);
  margin-right: 6px;
`;

const Pizza = styled.div`
  border: 1px solid ${LINE};
  border-radius: 4px;
  padding: 12px;
  margin-bottom: 12px;
  .head {
    display: flex;
    justify-content: space-between;
    gap: 8px;
  }
  .price {
    font-family: "Oswald", sans-serif;
    letter-spacing: 0.05rem;
  }
  small {
    color: ${INK_SOFT};
  }
`;

const Toppings = styled.div`
  display: flex;
  flex-direction: column;
  margin: 8px 0;
  label {
    min-height: 36px;
    display: flex;
    align-items: center;
    gap: 6px;
    margin: 0;
  }
  label.gone {
    color: ${INK_SOFT};
  }
  em {
    color: ${CRUST};
    font-size: 0.85rem;
  }
`;

const buttonBase = `
  font-family: "Oswald", sans-serif;
  text-transform: uppercase;
  letter-spacing: 0.05rem;
  min-height: 44px;
  padding: 0 16px;
  border-radius: 3px;
  cursor: pointer;
  &:disabled {
    opacity: 0.5;
    cursor: not-allowed;
  }
`;

const PrimaryButton = styled.button`
  ${buttonBase}
  background: ${PURPLE};
  color: white;
  border: none;
  margin-top: 4px;
`;

const SecondaryButton = styled.button`
  ${buttonBase}
  background: white;
  color: ${PURPLE};
  border: 1.5px solid ${PURPLE};
`;

const LinkButton = styled.button`
  background: none;
  border: none;
  color: ${PURPLE};
  text-decoration: underline;
  min-height: 44px;
  padding: 0 4px;
`;

const Lines = styled.ul`
  list-style: none;
  padding: 0;
  li {
    display: grid;
    grid-template-columns: 1fr auto auto;
    align-items: center;
    gap: 8px;
    border-bottom: 1px solid ${LINE};
  }
  .price {
    font-family: "Oswald", sans-serif;
  }
`;

const Slots = styled.div`
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(76px, 1fr));
  gap: 8px;
`;

const SlotButton = styled.button<{ selected: boolean }>`
  ${buttonBase}
  padding: 4px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  background: ${({ selected }) => (selected ? PURPLE : "white")};
  color: ${({ selected }) => (selected ? "white" : PURPLE)};
  border: 1.5px solid ${({ selected }) => (selected ? PURPLE : LINE)};
  small {
    font-family: "Raleway", sans-serif;
    text-transform: none;
    font-size: 0.7rem;
    min-height: 1em;
  }
`;

const Total = styled.p`
  display: flex;
  justify-content: space-between;
  font-family: "Oswald", sans-serif;
  text-transform: uppercase;
  letter-spacing: 0.05rem;
  margin-top: 16px;
`;
