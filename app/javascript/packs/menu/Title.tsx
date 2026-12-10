import React from "react";
import { parse, shortDate, shortTime } from "../../lib/dates";

import { useDeadlineContext } from "./Contexts";
import type { MenuPickupDay } from "../../types/api";

// What the schedule reads from a pickup day: a menu's or a pizza menu's
// (PreorderPickupDay has these too).
export type ScheduleDay = Pick<
  MenuPickupDay,
  "id" | "pickupAt" | "orderDeadlineAt"
>;

function PickupSchedule({ pickupDays }: { pickupDays: ScheduleDay[] }) {
  if (!pickupDays || pickupDays.length === 0) return null;

  return (
    <div
      style={{
        display: "flex",
        justifyContent: "center",
        gap: "16px",
        textAlign: "center",
        flexWrap: "wrap",
      }}
    >
      {pickupDays.map(({ id, pickupAt, orderDeadlineAt }) => {
        const pickup = parse(pickupAt);
        const deadline = parse(orderDeadlineAt);
        return (
          <div key={id} style={{ flex: "1 1 140px" }}>
            <span>{shortDate(pickup)}</span>
            <br />
            <span>pickup after {shortTime(pickup)}</span>
            <br />
            <span style={{ fontSize: "0.85em", opacity: 0.7 }}>
              order by {shortDate(deadline)} at {shortTime(deadline)}
            </span>
          </div>
        );
      })}
    </div>
  );
}

type TitleProps = {
  menu: {
    name: string;
    pickupDays: ScheduleDay[];
  };
  // the Pizza tab's panel stays mounted next to the Bread tab's, so it needs
  // its own id (pizza-menu-name)
  headingId?: string;
};

export default function Title({ menu, headingId = "menu-name" }: TitleProps) {
  const { name, pickupDays } = menu;
  const isClosed = useDeadlineContext().allClosed(menu);
  // "pizza-menu-name" → "pizza-deadline"; the bread menu keeps "deadline"
  const prefix = headingId.replace(/menu-name$/, "");

  return (
    <>
      <h2 id={headingId}>{name}</h2>
      {isClosed ? (
        <div
          id={`${prefix}past-deadline`}
          className="alert alert-secondary text-center py-3 my-4"
          role="alert"
        >
          <h6 className="alert-heading">Ordering is closed for this menu</h6>
          <PickupSchedule pickupDays={pickupDays} />
        </div>
      ) : (
        <div id={`${prefix}deadline`}>
          <small>
            <PickupSchedule pickupDays={pickupDays} />
          </small>
        </div>
      )}
    </>
  );
}
