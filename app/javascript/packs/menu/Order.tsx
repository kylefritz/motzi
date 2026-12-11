import React from "react";

import FeedbackForm from "./FeedbackForm";
import Subscription from "./Subscription";
import Cart from "./Cart";
import type { Menu as MenuType, MenuOrder, MenuUser } from "../../types/api";

type OrderProps = {
  menu: MenuType;
  // Orders are only returned alongside their user, but Layout can't prove it.
  user: MenuUser | null;
  order: MenuOrder;
  onEditOrder?: (() => void) | null;
  // false inside MenuTabs, which shows the subscriber header above every tab
  showSubscription?: boolean;
};

export default function Order({
  menu,
  user,
  order,
  onEditOrder,
  showSubscription = true,
}: OrderProps) {
  const { name } = menu;
  const {
    items: cart,
    comments,
    stripeReceiptUrl,
    stripeChargeAmount,
    creditsUsed,
  } = order;

  const isSubscriptionOrder = !stripeChargeAmount;
  return (
    <>
      <h2 id="menu-name">{name}</h2>

      <h3 className="mt-5 mb-4">We've got your order!</h3>

      <Cart {...{ cart, menu, stripeChargeAmount, creditsUsed }} />
      {stripeReceiptUrl && (
        <p className="text-center my-2">
          <a href={stripeReceiptUrl} target="_blank" rel="noopener">
            View receipt
          </a>
        </p>
      )}
      <div className="ml-2 mt-3">
        <h6>Feedback, Comments & Special Requests</h6>
        <p>{comments || <em>none</em>}</p>
      </div>

      {/* a card order can be changed too, as long as it costs no more */}
      {onEditOrder && (
        <div>
          <button
            type="button"
            className="btn btn-outline-primary btn-sm"
            onClick={onEditOrder}
          >
            Edit Order
          </button>
        </div>
      )}

      {isSubscriptionOrder && user && showSubscription && (
        <div className="mt-5">
          <Subscription user={user} />
        </div>
      )}
      <FeedbackForm />
    </>
  );
}
