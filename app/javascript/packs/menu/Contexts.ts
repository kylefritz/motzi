import React, { useContext } from "react";
import { isPast } from "../../lib/dates";
import _ from "lodash";
import type { MenuPickupDay, CreditBundle } from "../../types/api";

function pastDeadline(deadline: string) {
  return isPast(deadline);
}

type DayContextValue = {
  ignoreDeadline?: boolean | string | null;
};

type SettingsContextValue = {
  enablePayWhatYouCan?: boolean;
  // the note above the price (HTML from Admin → Marketing Site)
  payWhatYouCanHtml?: string;
  bundles?: CreditBundle[];
  onRefresh?: () => void;
  showCredits?: boolean;
};

const DayContext = React.createContext<DayContextValue | null>(null);
const SettingsContext = React.createContext<SettingsContextValue | null>(null);
export { DayContext, SettingsContext };

export function useSettingsContext(): SettingsContextValue {
  const ctx = useContext(SettingsContext);
  if (_.isNil(ctx)) {
    console.warn("SettingsContext is nil", ctx);
  }
  return ctx || ({} as SettingsContextValue);
}

// like useSettingsContext but just for prices & doesn't warn
export function usePriceContext() {
  const ctx = useContext(SettingsContext);
  const { showCredits = false } = ctx || {};
  return { showCredits };
}

export function useDeadlineContext() {
  const ctx = useContext(DayContext) || ({} as DayContextValue);

  const isClosed = (orderDeadlineAt: string) => {
    if (ctx.ignoreDeadline) {
      return false;
    }

    return pastDeadline(orderDeadlineAt);
  };

  const allClosed = ({
    pickupDays,
  }: {
    pickupDays?: Pick<MenuPickupDay, "orderDeadlineAt">[];
  }) => {
    if (ctx.ignoreDeadline) {
      return false;
    }
    if (pickupDays === undefined) {
      console.warn("called with pickupDays = undefined");
      return false;
    }

    // A menu still being built may have no pickup days: nothing to order for.
    const lastPickupDay = _.last(pickupDays);
    if (!lastPickupDay) {
      return true;
    }
    return isClosed(lastPickupDay.orderDeadlineAt);
  };

  return { ...ctx, isClosed, allClosed };
}
