import _ from "lodash";
import type { CartItem, MenuItem } from "../../types/api";

// "Apply credits" at holiday checkout. Mirrors CreditAllocation
// (app/models/credit_allocation.rb), which has the final say: credits pay for
// the menu's subscriber items that have a credit price, one at a time in cart
// order, until the balance runs out; everything else goes on the card. A line
// the balance only partly covers is split between the two.

// The pay-it-forward "item" the menu sends alongside the real ones
export const PAY_IT_FORWARD_ID = -1;

export function isCreditEligible(item: MenuItem | undefined): boolean {
  return (
    !!item &&
    item.id !== PAY_IT_FORWARD_ID &&
    item.subscriber &&
    item.credits > 0
  );
}

export type CreditSplit = {
  creditCart: CartItem[];
  cardCart: CartItem[];
  creditsApplied: number;
};

export function splitCart({
  cart,
  items,
  balance,
}: {
  cart: CartItem[];
  items: MenuItem[];
  balance: number;
}): CreditSplit {
  const itemsById = _.keyBy(items, ({ id }) => id);
  let remaining = Math.max(Math.floor(balance), 0);
  const creditCart: CartItem[] = [];
  const cardCart: CartItem[] = [];

  cart.forEach((line) => {
    const item = itemsById[line.itemId];
    const unit = isCreditEligible(item) ? item.credits : 0;
    const covered =
      unit > 0 ? Math.min(line.quantity, Math.floor(remaining / unit)) : 0;
    remaining -= covered * unit;
    if (covered > 0) {
      creditCart.push({ ...line, quantity: covered });
    }
    if (line.quantity > covered) {
      cardCart.push({ ...line, quantity: line.quantity - covered });
    }
  });

  const creditsApplied = _.sumBy(
    creditCart,
    ({ itemId, quantity }) => itemsById[itemId].credits * quantity
  );
  return { creditCart, cardCart, creditsApplied };
}

// Whether to offer "Apply credits": a signed-in member with credits, and
// something in the cart they can pay for.
export function canApplyCredits({
  cart,
  items,
  balance,
}: {
  cart: CartItem[];
  items: MenuItem[];
  balance: number | null | undefined;
}): boolean {
  if (!balance || balance <= 0) {
    return false;
  }
  return splitCart({ cart, items, balance }).creditsApplied > 0;
}
