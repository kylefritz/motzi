import React, { createContext, useContext, useRef, useState } from "react";
import { sortBy, isNumber, uniqBy } from "lodash";
import { dayLabel, needsDates, weekday } from "../../lib/dates";

import Price from "./Price";
import Quantity from "./Quantity";
import { useDeadlineContext } from "./Contexts";
import type { MenuItem, MenuItemPickupDay } from "../../types/api";

// "Thursday" → "Thu": three letters, like the dated labels ("Thu 12/17")
function shortDay(day: string) {
  return day.slice(0, 3);
}

// Whether this menu's days need dates (needsDates): set once by Items for
// every item's day buttons.
const WithDates = createContext(false);

// "Thu" or "Thursday"; "Thu 12/17" or "Thursday 12/17" when dates are needed
function pickupLabel(iso: string, withDate: boolean, long = false) {
  if (withDate) return dayLabel(iso, { withDate, long });
  const day = weekday(iso);
  return long ? day : shortDay(day);
}

type DayButtonProps = MenuItemPickupDay & {
  itemId: number;
  onSetDayId: (dayId: number) => void;
};

export function DayButton({
  itemId,
  pickupAt,
  orderDeadlineAt,
  remaining,
  id: dayId,
  onSetDayId,
}: DayButtonProps) {
  const withDate = useContext(WithDates);
  const day = pickupLabel(pickupAt, withDate, true);
  const short = pickupLabel(pickupAt, withDate);
  const isPastDeadline = useDeadlineContext().isClosed(orderDeadlineAt);

  if (isPastDeadline) {
    // the day, crossed out, like the closed day in the pickup filter above
    return (
      <button
        type="button"
        className="btn btn-outline-primary btn-sm mr-2 mb-2"
        disabled={true}
        aria-label={`${short} (ordering closed)`}
        title="Ordering closed"
        style={{ textDecoration: "line-through" }}
        data-whats-new="closed-day-button"
      >
        <span className="d-block d-md-none">{short}</span>
        <span className="d-none d-md-block">{day}</span>
      </button>
    );
  }

  if (remaining < 1) {
    const [closedShort, closedLong] = [
      withDate ? `${short} sold out` : "Sold Out",
      `${short} Sold Out`,
    ];

    return (
      <button
        type="button"
        className="btn btn-outline-primary btn-sm mr-2 mb-2"
        disabled={true}
      >
        <span className="d-block d-md-none">{closedShort}</span>
        <span className="d-none d-md-block">{closedLong}</span>
      </button>
    );
  }

  return (
    <div key={day}>
      <button
        type="button"
        className="btn btn-primary btn-sm mr-2 mb-2"
        data-testid={`pickup-day-${itemId}-${dayId}`}
        onClick={() => onSetDayId(dayId)}
      >
        <span className="d-block d-md-none">{short}</span>
        <span className="d-none d-md-block">{day}</span>
      </button>
      {isNumber(remaining) && remaining < 5 && (
        <div className="text-info text-center mt-1">
          <small>{remaining} left!</small>
        </div>
      )}
    </div>
  );
}

type DayButtonsProps = Pick<MenuItem, "description" | "pickupDays"> & {
  itemId: number;
  onSetDayId?: (dayId: number) => void;
};

function DayButtons({
  description,
  onSetDayId,
  pickupDays,
  itemId,
}: DayButtonsProps) {
  return (
    <>
      {onSetDayId && (
        <div className="mt-2" style={{ display: "flex", flexWrap: "wrap" }}>
          {sortBy(pickupDays, (p) => p.pickupAt).map((props) => (
            <DayButton
              key={props.id}
              onSetDayId={onSetDayId}
              itemId={itemId}
              {...props}
            />
          ))}
        </div>
      )}
      <div style={{ lineHeight: "normal" }}>
        <small>{description}</small>
      </div>
    </>
  );
}

function QuantityAdd({
  quantity,
  onAdd,
  onQuantity,
  onCancel,
  day,
  max,
  itemId,
}: {
  quantity: number;
  onAdd: () => void;
  onQuantity: (next: number) => void;
  onCancel: () => void;
  day: string;
  max: number;
  itemId: number;
}) {
  return (
    <>
      <div>
        Pickup: <strong className="pr-3">{day}</strong>
      </div>
      <div>
        Qty: <strong className="pr-3">{quantity}</strong>
      </div>
      <Quantity defaultQuantity={quantity} onChange={onQuantity} max={max} />
      <div className="mt-2">
        <button
          onClick={onAdd}
          className="btn btn-primary btn-sm mr-2"
          data-testid={`add-to-cart-${itemId}`}
        >
          <span className="d-block d-md-none">Add</span>
          <span className="d-none d-md-block">Add to cart</span>
        </button>
        <button onClick={onCancel} className="btn btn-secondary btn-sm">
          Cancel
        </button>
      </div>
    </>
  );
}

type OrderingProps = MenuItem & {
  itemId: number;
  onChange?: (payload: { pickupDayId: number; quantity: number }) => void;
};

function Ordering(props: OrderingProps) {
  const [pickupDayId, setPickupDayId] = useState<number | null>(null);
  const [wasAdded, setWasAdded] = useState(false);
  const [quantity, setQuantity] = useState(1);
  const resetTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const { onChange, pickupDays, itemId } = props;
  const withDate = useContext(WithDates);

  const handleAdd = () => {
    if (!onChange || pickupDayId === null) {
      return;
    }
    onChange({ pickupDayId, quantity });
    setWasAdded(true);
    const reset = () => {
      setWasAdded(false);
      setPickupDayId(null);
      setQuantity(1);
    };

    const isTestEnv =
      typeof process !== "undefined" && process.env?.NODE_ENV === "test";
    if (!isTestEnv) {
      resetTimerRef.current = setTimeout(reset, 1.5 * 1000);
    }
  };

  React.useEffect(() => {
    return () => {
      if (resetTimerRef.current) {
        clearTimeout(resetTimerRef.current);
      }
    };
  }, []);

  if (wasAdded) {
    return <p className="text-success my-3">Added to cart!</p>;
  }

  // The chosen day can drop off the item when the menu refreshes (its
  // deadline passed or it sold out); then show the day buttons again
  // (error_events #4183).
  const chosenDay = pickupDayId
    ? pickupDays.find(({ id }) => pickupDayId === id)
    : undefined;

  if (chosenDay) {
    const { remaining, pickupAt } = chosenDay;
    const day = pickupLabel(pickupAt, withDate, true);

    return (
      <QuantityAdd
        quantity={quantity}
        onQuantity={setQuantity}
        onAdd={handleAdd}
        day={day}
        max={remaining}
        itemId={itemId}
        onCancel={() => setPickupDayId(null)}
      />
    );
  }

  return (
    <DayButtons onSetDayId={onChange ? setPickupDayId : undefined} {...props} />
  );
}

type ItemProps = MenuItem & {
  onChange?: (payload: { pickupDayId: number; quantity: number }) => void;
};

export function Item(props: ItemProps) {
  const { id, price, credits, image, name } = props;
  return (
    <div className="col-6 mb-4" data-testid={`item-${id}`}>
      <img
        src={image ?? undefined}
        alt={name}
        className="img-fluid"
        style={{ objectFit: "contain" }}
      />
      <div>{name}</div>
      <Price {...{ price, credits }} />
      <Ordering {...props} itemId={id} />
    </div>
  );
}

type ItemsProps = {
  items: MenuItem[];
  onAddToCart?: (
    item: MenuItem & { quantity: number; pickupDayId: number }
  ) => void;
};

type DayOption = { id: number; label: string; orderDeadlineAt: string };

// The pickup days anything on this menu can be picked up, soonest first,
// labeled "Thu"; "Thu 12/17" when the days span more than one week
// (needsDates), as on a holiday menu or one with two Thursdays.
export function dayOptions(items: MenuItem[]): DayOption[] {
  const days = sortBy(
    uniqBy(
      items.flatMap((item) => item.pickupDays),
      (day) => day.id
    ),
    (day) => day.pickupAt
  );
  const withDate = needsDates(days.map((day) => day.pickupAt));
  return days.map(({ id, pickupAt, orderDeadlineAt }) => ({
    id,
    label: pickupLabel(pickupAt, withDate),
    orderDeadlineAt,
  }));
}

// "Only Thursday": narrows the menu to what can be picked up that day, and
// each item's day buttons to just that day. Shown when there's a choice.
function DayFilter({
  options,
  selected,
  onSelect,
}: {
  options: DayOption[];
  selected: number | null;
  onSelect: (id: number | null) => void;
}) {
  const { isClosed } = useDeadlineContext();
  const choices: { id: number | null; label: string; closed?: boolean }[] = [
    { id: null, label: "All days" },
    ...options.map((o) => ({ ...o, closed: isClosed(o.orderDeadlineAt) })),
  ];
  return (
    <div
      className="d-flex flex-wrap align-items-center mt-2"
      role="group"
      aria-label="Show items for pickup on"
      data-testid="day-filter"
      data-whats-new="pickup-day-filter"
    >
      <small className="text-muted mr-2 mb-2">Pickup:</small>
      {choices.map(({ id, label, closed }) => (
        <button
          key={id ?? "all"}
          type="button"
          aria-pressed={selected === id}
          // ordering for that day has closed: crossed out, still clickable
          aria-label={closed ? `${label} (ordering closed)` : undefined}
          title={closed ? "Ordering closed" : undefined}
          style={closed ? { textDecoration: "line-through" } : undefined}
          className={`btn btn-sm mr-2 mb-2 ${
            selected === id ? "btn-primary" : "btn-outline-primary"
          }`}
          onClick={() => onSelect(id)}
        >
          {label}
        </button>
      ))}
    </div>
  );
}

export default function Items({
  items,
  onAddToCart: handleAddToCart,
}: ItemsProps) {
  const options = dayOptions(items);
  const withDate = needsDates(
    items.flatMap((i) => i.pickupDays.map((d) => d.pickupAt))
  );
  const [dayId, setDayId] = useState<number | null>(null);
  // a day that's gone from the menu (it changed underneath) means all days
  const selected = options.some((o) => o.id === dayId) ? dayId : null;

  const shown =
    selected === null
      ? items
      : items
          .filter((i) => i.pickupDays.some((d) => d.id === selected))
          .map((i) => ({
            ...i,
            pickupDays: i.pickupDays.filter((d) => d.id === selected),
          }));

  return (
    <>
      {options.length > 1 && (
        <DayFilter options={options} selected={selected} onSelect={setDayId} />
      )}
      <WithDates.Provider value={withDate}>
        <div className="row mt-2">
          {shown.map((i) => (
            <Item
              key={i.id}
              {...i}
              onChange={
                handleAddToCart
                  ? ({ quantity, pickupDayId }) =>
                      handleAddToCart({ ...i, quantity, pickupDayId })
                  : undefined
              }
            />
          ))}
          {/* only a chosen day can leave nothing to show; an empty menu is
              said by the page around it (Menu, Marketplace) */}
          {selected !== null && shown.length === 0 && (
            <p className="col-12 text-muted">Nothing for that day this week.</p>
          )}
        </div>
      </WithDates.Provider>
    </>
  );
}
