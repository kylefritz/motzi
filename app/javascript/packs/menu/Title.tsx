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

function PickupSchedule({
  pickupDays,
  band = false,
  duringService = false,
}: {
  pickupDays: ScheduleDay[];
  band?: boolean;
  // past every deadline but still taking orders (pizza during service)
  duringService?: boolean;
}) {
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
            {/* white on purple needs more than 0.7 to stay easy to read */}
            <span style={{ fontSize: "0.85em", opacity: band ? 0.85 : 0.7 }}>
              {duringService
                ? "still taking orders"
                : `order by ${shortDate(deadline)} at ${shortTime(deadline)}`}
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
  // "band": inside the Pizza tab's purple band (pizza/styles Band), which
  // sets the white text; the closed box sits a little tighter
  variant?: "plain" | "band";
  // still taking orders though every deadline has passed (a pizza night
  // ordering during service), so it doesn't say closed
  open?: boolean;
};

export default function Title({
  menu,
  headingId = "menu-name",
  variant = "plain",
  open = false,
}: TitleProps) {
  const band = variant === "band";
  const { name, pickupDays } = menu;
  const allClosed = useDeadlineContext().allClosed(menu);
  const isClosed = !open && allClosed;
  // "pizza-menu-name" → "pizza-deadline"; the bread menu keeps "deadline"
  const prefix = headingId.replace(/menu-name$/, "");

  return (
    <>
      <h2 id={headingId}>{name}</h2>
      {isClosed ? (
        <div
          id={`${prefix}past-deadline`}
          className={`alert alert-secondary text-center py-3 ${band ? "mt-2 mb-0" : "my-4"}`}
          role="alert"
        >
          <h6 className="alert-heading">Ordering is closed for this menu</h6>
          <PickupSchedule pickupDays={pickupDays} band={band} />
        </div>
      ) : (
        <div id={`${prefix}deadline`}>
          <small>
            <PickupSchedule
              pickupDays={pickupDays}
              band={band}
              duringService={open}
            />
          </small>
        </div>
      )}
    </>
  );
}
