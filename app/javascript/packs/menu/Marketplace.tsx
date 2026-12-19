import React, { useState } from "react";
import _ from "lodash";
import pluralize from "pluralize";
import { formatMoney } from "../../lib/money";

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
import ApplyCredits from "./ApplyCredits";
import { canApplyCredits, splitCart } from "./creditSplit";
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
  // the signed-in member's credit balance, on a menu where credits can pay
  // for its subscriber items (the holiday menu's "Apply credits"); null
  // otherwise
  creditBalance?: number | null;
};

export default function Marketplace({
  menu,
  onCreateOrder,
  editingOrder = null,
  onStopEditing,
  creditBalance = null,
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

  // "Apply credits": credits pay for the subscriber items, the card the rest.
  // The card part's price starts at its suggested total (cardPrice null) and
  // goes back to it whenever the cart or the checkbox changes.
  // Checked by default whenever it's offered, so credits are used without
  // asking; once the member unchecks it, it stays off for this visit.
  const [creditsOptedOut, setCreditsOptedOut] = useState(false);
  const applyCreditsChecked = !creditsOptedOut;
  const [cardPrice, setCardPrice] = useState<number | null>(null);
  const creditsOffered =
    !editingOrder &&
    canApplyCredits({ cart, items: menu.items, balance: creditBalance });
  const applyingCredits = creditsOffered && applyCreditsChecked;
  const split = applyingCredits
    ? splitCart({ cart, items: menu.items, balance: creditBalance ?? 0 })
    : null;
  const payCart = split ? split.cardCart : cart;
  const pricing = cartPricing({
    cart: payCart,
    items: menu.items,
    enablePayWhatYouCan: menu.enablePayWhatYouCan,
  });
  const payPrice = split
    ? split.cardCart.length
      ? (cardPrice ?? pricing.suggestedTotal)
      : 0
    : price;
  const setPayPrice = split ? setCardPrice : setPrice;

  const totalPrice =
    split && !split.cardCart.length ? 0 : applyTip(payPrice, tip);
  const canPay = () => {
    // a member applying credits is signed in: no email to check
    if (split) {
      return true;
    }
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
    if (split) {
      // the member's own account: no email, so the server takes the
      // signed-in member, and checks the split is still what they saw
      return onCreateOrder({
        comments,
        cart,
        price: finalPrice,
        applyCredits: true,
        creditsApplied: split.creditsApplied,
        ...payment,
      }).finally(() => setSubmitting(false));
    }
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
  // an order placed with "Apply credits" is split again by the server
  // (OrdersController#reapply_holiday_credits!), which says what's allowed
  const usedCredits =
    editingOrder?.items.some(({ paidWithCredits }) => paidWithCredits) ?? false;
  const overPaid = cardOrder && !usedCredits && (total.price ?? 0) > paidFor;
  // An order paid only with credits may take things the credits don't cover:
  // the split is worked out again, with the credits the order holds back in
  // the balance, and the card pays for the rest at its price
  // (OrdersController#charge_for_edit!).
  const editSplit =
    editingOrder && usedCredits && !cardOrder
      ? splitCart({
          cart,
          items: menu.items,
          balance: (creditBalance ?? 0) + editingOrder.creditsUsed,
        })
      : null;
  const editCardDue = editSplit?.cardCart.length
    ? (cartTotal({ cart: editSplit.cardCart, items: menu.items }).price ?? 0)
    : 0;
  const itemNames = (lines: CartItem[]) =>
    _.uniq(
      lines.map(({ itemId }) => _.find(menu.items, { id: itemId })?.name)
    ).filter(Boolean) as string[];
  const editCardNames = itemNames(editSplit?.cardCart ?? []);

  // Resolves with the server's response so a card that needs 3D Secure can
  // finish it and pay again (see buy/Card).
  const handlePayEdit = (payment: PaymentSubmission) => {
    setSubmitting(true);
    setEditError(null);
    return onCreateOrder({
      comments,
      cart,
      cardAmount: editCardDue,
      ...payment,
    }).finally(() => setSubmitting(false));
  };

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
    setCardPrice(null);
  };

  const handleRemoveFromCart = (
    itemId: CartItem["itemId"],
    quantity: CartItem["quantity"],
    pickupDayId: CartItem["pickupDayId"]
  ) => {
    const newCartPrice = rmCartItem(itemId, quantity, pickupDayId);
    setPrice(newCartPrice);
    setCardPrice(null);
  };

  const handleApplyCredits = (checked: boolean) => {
    setCreditsOptedOut(!checked);
    setCardPrice(null);
  };

  if (!marketplaceItems.length) {
    console.warn("marketplace has no items", marketplaceItems);
    return (
      <>
        <Title menu={menu} />
        {/* a week left blank on purpose says where to order instead */}
        <div data-whats-new="empty-menu-note">
          <BakersNote note={menu.menuNote} />
        </div>
        <p className="text-center my-5" data-testid="nothing-on-sale">
          Nothing's on sale right now. Check back soon!
        </p>
      </>
    );
  }

  const { menuNote, enablePayWhatYouCan } = menu;
  const belowMinimum = isBelowMinimum(payPrice, pricing.minimum);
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

      {/* What's New "Show me" for a member on the holiday menu lands here:
          "Apply credits" appears below once a bread is in the cart */}
      <div
        data-whats-new={
          creditBalance !== null ? "holiday-apply-credits" : undefined
        }
      >
        <Cart
          {...{ cart, menu, rmCartItem: handleRemoveFromCart }}
          // a credits order being edited totals in credits (and the card
          // part), not every line in dollars as if the card paid for all
          {...(editSplit && {
            creditsUsed: editSplit.creditsApplied,
            stripeChargeAmount: editCardDue > 0 ? editCardDue : null,
          })}
        />
      </div>

      {editingOrder ? (
        <div className="mt-3" data-testid="card-order-edit">
          {editSplit ? (
            editCardDue > 0 ? (
              <p data-testid="edit-card-due" data-whats-new="holiday-edit-card">
                {editSplit.creditsApplied > 0 && (
                  <>
                    {pluralize("credit", editSplit.creditsApplied, true)} pay
                    for {itemNames(editSplit.creditCart).join(", ")}.{" "}
                  </>
                )}
                <strong>{formatMoney(editCardDue)}</strong> for{" "}
                {editCardNames.join(", ")} goes on your card when you save.
              </p>
            ) : (
              <p className="text-muted">
                Your credits are applied again when you save.
              </p>
            )
          ) : usedCredits ? (
            <p className="text-muted">
              Your credits are applied again when you save. Anything they
              don&apos;t cover can&apos;t cost more on your card than before.
            </p>
          ) : (
            cardOrder && (
              <p className="text-muted">
                Card orders can be changed as long as the total doesn&apos;t go
                up.
              </p>
            )
          )}
          {(editError || overPaid) && (
            <p className="text-danger" role="alert">
              {editError ??
                "This costs more than your order did. Take something off, or email us to add to a card order."}
            </p>
          )}
          {editCardDue > 0 ? (
            // the amount is fixed: what the added items cost
            <Payment
              price={editCardDue}
              stripeApiKey={stripeApiKey}
              onPay={handlePayEdit}
              minPrice={editCardDue}
              maxPrice={editCardDue}
              submitting={submitting}
              disabled={disabled}
            />
          ) : (
            <button
              type="button"
              className="btn btn-primary btn-block"
              disabled={submitting || overPaid || disabled}
              onClick={handleSaveEdit}
            >
              {submitting ? "Saving..." : "Save changes"}
            </button>
          )}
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
    const allCredits = split !== null && split.cardCart.length === 0;
    // pay what you can, set to $0 for a cart with things in it
    const payingNothing =
      enablePayWhatYouCan &&
      !allCredits &&
      !_.isEmpty(cart) &&
      totalPrice === 0;
    return (
      <>
        {creditsOffered && (
          <ApplyCredits
            checked={applyCreditsChecked}
            onChange={handleApplyCredits}
            balance={creditBalance ?? 0}
            split={split}
            cardTotal={typeof totalPrice === "number" ? totalPrice : 0}
            disabled={disabled}
          />
        )}
        {!split && (
          <div className="mt-3">
            <Account onChange={setAccount} disabled={disabled} />
          </div>
        )}
        {enablePayWhatYouCan && !allCredits ? (
          <PayWhatYouCan
            // a fresh input when the price starts over (cart or checkbox)
            key={split ? "card-part" : "whole-cart"}
            price={payPrice}
            onPricedChanged={setPayPrice}
            disabled={disabled}
            tip={tip}
            onTip={setTip}
            pricing={pricing}
          />
        ) : (
          <br />
        )}
        {payingNothing && (
          // a $0 order skips the card; say so, in case the 0 was a slip
          <p
            className="text-muted small"
            data-testid="paying-nothing"
            data-whats-new="paying-nothing"
          >
            You&apos;re paying $0 for this order. To pay by card, change the
            amount above.
            {creditsOffered && !applyCreditsChecked && (
              <>
                {" "}
                To use your credits, check &ldquo;Apply credits&rdquo; above.
              </>
            )}
          </p>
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
