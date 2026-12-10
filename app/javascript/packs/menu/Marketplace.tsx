import React, { useState } from "react";
import _ from "lodash";
import { formatMoney } from "accounting";

import BakersNote from "./BakersNote";
import Cart, { cartTotal, useCart, type AddToCartPayload } from "./Cart";
import Title from "./Title";
import Account from "./Account";
import Items from "./Items";
import PayItForward from "./PayItForward";
import Payment from "../buy/Payment";
import { applyTip } from "../buy/Tip";
import { cartPricing, isBelowMinimum, MAX_ABOVE_MINIMUM } from "../buy/pricing";
import PayWhatYouCan from "../buy/PayWhatYouCan";
import FeedbackForm from "./FeedbackForm";
import { useDeadlineContext } from "./Contexts";
import type {
  CartItem,
  MarketplaceOrderRequest,
  Menu as MenuType,
  MenuOrder,
  PaymentSubmission,
  SaveOrder,
} from "../../types/api";

type AccountInfo = Pick<
  MarketplaceOrderRequest,
  "email" | "firstName" | "lastName" | "phone" | "mailingList"
>;

type MarketplaceProps = {
  menu: MenuType;
  onCreateOrder: SaveOrder;
  // a card-paid order being changed (#489): no payment, and the new cart
  // may cost no more than the old one
  editingOrder?: MenuOrder | null;
  onStopEditing?: () => void;
};

export default function Marketplace({
  menu,
  onCreateOrder,
  editingOrder = null,
  onStopEditing,
}: MarketplaceProps) {
  const { cart, addToCart, rmCartItem, total, marketplaceItems, payItForward } =
    useCart({
      order: editingOrder,
      items: menu.items,
    });
  const [submitting, setSubmitting] = useState(false);
  const [comments, setComments] = useState<string | null>(
    editingOrder?.comments ?? null
  );
  const [editError, setEditError] = useState<string | null>(null);
  const [account, setAccount] = useState<AccountInfo>({
    firstName: "",
    lastName: "",
    email: "",
    phone: "",
    mailingList: false,
  });
  const [price, setPrice] = useState<number | null>(total.price);
  const [tip, setTip] = useState<string | null>(null);
  const { allClosed } = useDeadlineContext();

  const totalPrice = applyTip(price, tip);
  const canPay = () => {
    if (_.isEmpty(account.email)) {
      alert("Enter email!");
      return false;
    }
    if (!/\S+@\S+\.\S+/.test(account.email)) {
      alert("Invalid email");
      return false;
    }
    return true;
  };

  // Resolves with the server's response so a card that needs 3D Secure can
  // finish it and pay again (see buy/Card).
  const handlePay = (payment: PaymentSubmission) => {
    console.log("handlePay", { payment, price: totalPrice });
    setSubmitting(true);

    // send the stripe payment to rails to complete purchase
    const finalPrice = typeof totalPrice === "number" ? totalPrice : 0;
    return onCreateOrder({
      ...account,
      comments,
      cart,
      price: finalPrice,
      ...payment,
    }).finally(() => setSubmitting(false));
  };

  // The cart before this edit, at today's prices; the server checks it
  // against what was paid (OrdersController#reject_adding_to_paid_order!)
  const paidFor = editingOrder
    ? (cartTotal({ cart: editingOrder.items, items: menu.items }).price ?? 0)
    : 0;
  const cardOrder = editingOrder?.stripeChargeAmount != null;
  const overPaid = cardOrder && (total.price ?? 0) > paidFor;

  const handleSaveEdit = () => {
    if (_.isEmpty(cart)) {
      setEditError("Your order is empty. Add something back to save it.");
      return;
    }
    setSubmitting(true);
    setEditError(null);
    onCreateOrder({ comments, cart }, { throwErrors: true })
      .catch((err: Error) => setEditError(err.message))
      .finally(() => setSubmitting(false));
  };

  const handleAddToCart = (item: AddToCartPayload) => {
    const newCartPrice = addToCart(item);
    setPrice(newCartPrice);
  };

  const handleRemoveFromCart = (
    itemId: CartItem["itemId"],
    quantity: CartItem["quantity"],
    pickupDayId: CartItem["pickupDayId"]
  ) => {
    const newCartPrice = rmCartItem(itemId, quantity, pickupDayId);
    setPrice(newCartPrice);
  };

  if (!marketplaceItems.length) {
    console.warn("marketplace has no items", marketplaceItems);
    return (
      <>
        <Title menu={menu} />
        <p className="text-center my-5" data-testid="nothing-on-sale">
          Nothing's on sale right now. Check back soon!
        </p>
      </>
    );
  }

  const { menuNote, enablePayWhatYouCan } = menu;
  const pricing = cartPricing({
    cart,
    items: menu.items,
    enablePayWhatYouCan,
  });
  const belowMinimum = isBelowMinimum(price, pricing.minimum);
  const menuClosed = allClosed(menu);
  const disabled = menuClosed || !onCreateOrder;
  const stripeApiKey = window.gon?.stripeApiKey;
  return (
    <>
      <Title menu={menu} />

      <BakersNote note={menuNote} />

      <h5>Menu</h5>
      <Items items={marketplaceItems} onAddToCart={handleAddToCart} />
      {payItForward && (
        <PayItForward
          {...payItForward}
          onAddToCart={handleAddToCart}
          disabled={disabled}
        />
      )}

      <h5>Comments & Special Requests</h5>
      <div className="row mt-2 mb-3">
        <div className="col">
          <textarea
            placeholder="Comments & special requests"
            defaultValue={comments ?? undefined}
            onChange={(e) => setComments(e.target.value)}
            className="form-control"
            disabled={disabled}
          />
        </div>
      </div>

      <Cart {...{ cart, menu, rmCartItem: handleRemoveFromCart }} />

      {editingOrder ? (
        <div className="mt-3" data-testid="card-order-edit">
          {cardOrder && (
            <p className="text-muted">
              Card orders can be changed as long as the total doesn't go up.
            </p>
          )}
          {(editError || overPaid) && (
            <p className="text-danger" role="alert">
              {editError ??
                "This costs more than your order did. Take something off, or email us to add to a card order."}
            </p>
          )}
          <button
            type="button"
            className="btn btn-primary btn-block"
            disabled={submitting || overPaid || disabled}
            onClick={handleSaveEdit}
          >
            {submitting ? "Saving..." : "Save changes"}
          </button>
          <button
            type="button"
            className="btn btn-link btn-block"
            disabled={submitting}
            onClick={onStopEditing}
          >
            Keep my order as is
          </button>
          <FeedbackForm />
        </div>
      ) : (
        checkout()
      )}
    </>
  );

  // paying: who you are, pay what you can, the card (not when editing)
  function checkout() {
    return (
      <>
        <div className="mt-3">
          <Account onChange={setAccount} disabled={disabled} />
        </div>
        {enablePayWhatYouCan ? (
          <PayWhatYouCan
            price={price}
            onPricedChanged={setPrice}
            disabled={disabled}
            tip={tip}
            onTip={setTip}
            pricing={pricing}
          />
        ) : (
          <br />
        )}
        <Payment
          price={_.isEmpty(cart) ? null : totalPrice}
          stripeApiKey={stripeApiKey}
          onPay={handlePay}
          canPay={canPay}
          maxPrice={pricing.minimum + MAX_ABOVE_MINIMUM}
          submitting={submitting}
          disabled={disabled}
          blockedText={
            !_.isEmpty(cart) && belowMinimum
              ? `Enter at least ${formatMoney(pricing.minimum)}`
              : null
          }
        />
        <FeedbackForm />
      </>
    );
  }
}
