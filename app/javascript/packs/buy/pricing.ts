import _ from "lodash";
import type { CartItem, MenuItem } from "../../types/api";

// Mirrors OrderPricing (app/models/order_pricing.rb), which has the final say.
// Pay-what-you-can lines carry a suggested price the customer may go under;
// fixed lines are owed in full, so their total is the order's minimum.

// Upper bound on the amount beyond the minimum (OrderPricing::MAX_ABOVE_MINIMUM)
export const MAX_ABOVE_MINIMUM = 250;

type PricedLine = {
  itemId: number;
  name: string;
  quantity: number;
  subtotal: number;
};

export type CartPricing = {
  fixedLines: PricedLine[];
  pwycLines: PricedLine[];
  fixedSubtotal: number;
  suggestedPwycSubtotal: number;
  suggestedTotal: number;
  minimum: number;
  // what a comp link may pay for (OrderPricing#comp_eligible_subtotal): the
  // Motzi-made (pay-what-you-can) items, never a maker's fixed-price item or
  // pay it forward
  compEligibleSubtotal: number;
  // the fixed-price part of that (Motzi items while the shop's pay what you
  // can is off), which a comp lowers the minimum by
  fixedCompEligibleSubtotal: number;
};

// Pay it forward isn't a menu item (Cart's PAY_IT_FORWARD_ID)
const PAY_IT_FORWARD_ID = -1;

function isPayWhatYouCan(
  item: Pick<MenuItem, "payWhatYouCan"> | undefined,
  enablePayWhatYouCan: boolean
) {
  return enablePayWhatYouCan && (item?.payWhatYouCan ?? true);
}

const roundCents = (amount: number) => Math.round(amount * 100) / 100;

export function cartPricing({
  cart,
  items,
  enablePayWhatYouCan,
}: {
  cart: CartItem[];
  items: MenuItem[];
  enablePayWhatYouCan: boolean;
}): CartPricing {
  const itemsById = _.keyBy(items, ({ id }) => id);
  const lines = cart.flatMap(({ itemId, quantity }) => {
    const item = itemsById[itemId];
    if (!item) {
      return [];
    }
    const line: PricedLine = {
      itemId,
      name: item.name,
      quantity,
      subtotal: roundCents(item.price * quantity),
    };
    return [
      {
        line,
        pwyc: isPayWhatYouCan(item, enablePayWhatYouCan),
        compEligible:
          itemId !== PAY_IT_FORWARD_ID && (item.payWhatYouCan ?? true),
      },
    ];
  });

  const fixedLines = lines.filter(({ pwyc }) => !pwyc).map(({ line }) => line);
  const pwycLines = lines.filter(({ pwyc }) => pwyc).map(({ line }) => line);
  const sum = (ls: PricedLine[]) => roundCents(_.sumBy(ls, "subtotal"));
  const fixedSubtotal = sum(fixedLines);
  const suggestedPwycSubtotal = sum(pwycLines);

  return {
    fixedLines,
    pwycLines,
    fixedSubtotal,
    suggestedPwycSubtotal,
    suggestedTotal: roundCents(fixedSubtotal + suggestedPwycSubtotal),
    minimum: fixedSubtotal,
    compEligibleSubtotal: sum(
      lines.filter(({ compEligible }) => compEligible).map(({ line }) => line)
    ),
    fixedCompEligibleSubtotal: sum(
      lines
        .filter(({ pwyc, compEligible }) => compEligible && !pwyc)
        .map(({ line }) => line)
    ),
  };
}

export type CompPricing = {
  // comp link dollars this cart spends
  comp: number;
  // the card's minimum and suggested price once the comp is spent
  minimum: number;
  suggestedTotal: number;
};

// Mirrors OrderPricing#comp_applied and #minimum_after_comp: the comp pays
// all it can of what it may pay for, and only lowers the minimum by the
// fixed-price part of that, so a maker's item always goes on the card.
export function applyComp(pricing: CartPricing, balance: number): CompPricing {
  const comp = roundCents(
    Math.max(0, Math.min(balance, pricing.compEligibleSubtotal))
  );
  const minimum = roundCents(
    pricing.minimum - Math.min(comp, pricing.fixedCompEligibleSubtotal)
  );
  return {
    comp,
    minimum,
    suggestedTotal: roundCents(
      Math.max(minimum, pricing.suggestedTotal - comp)
    ),
  };
}

export function isBelowMinimum(price: number | null, minimum: number) {
  if (minimum <= 0) {
    return false;
  }
  if (price === null || Number.isNaN(price)) {
    return true;
  }
  // In cents: a float total (4.35 + 2.10 = 6.449999999999999) must not read
  // as under its own rounded minimum (6.45). The server rounds the same way.
  return Math.round(price * 100) < Math.round(minimum * 100);
}
