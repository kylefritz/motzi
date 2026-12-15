import React, { useState } from "react";
import _ from "lodash";

import BakersNote from "./BakersNote";
import BuyCredits from "../buy/App";
import Cart, { useCart, orderCredits } from "./Cart";
import Title from "./Title";
import Items from "./Items";
import PayItForward from "./PayItForward";
import SkipNote from "./SkipNote";
import FeedbackForm from "./FeedbackForm";
import Subscription from "./Subscription";
import { useDeadlineContext } from "./Contexts";
import type {
  Menu as MenuType,
  MenuOrder,
  MenuOrderRequest,
  MenuUser,
} from "../../types/api";

type MenuProps = {
  menu: MenuType;
  order: MenuOrder | null;
  user: MenuUser;
  onCreateOrder: (order: MenuOrderRequest) => Promise<unknown>;
  onShowEmailSettings?: () => void;
  // false inside MenuTabs, which shows the subscriber header above every tab
  showSubscription?: boolean;
};

export default function Menu({
  menu,
  order,
  user,
  onCreateOrder,
  onShowEmailSettings,
  showSubscription = true,
}: MenuProps) {
  const {
    cart,
    removedItems,
    addToCart,
    rmCartItem,
    total,
    subscriberItems,
    payItForward,
  } = useCart({
    order,
    items: menu.items,
  });
  const [comments, setComments] = useState<string | null>(
    _.get(order, "comments", null)
  );
  const [isSubmitting, setIsSubmitting] = useState(false);
  const { allClosed } = useDeadlineContext();

  const cancelling = !!order && _.isEmpty(cart);

  const handleCreateOrder = () => {
    if (cancelling) {
      // an empty cart on an order you've placed cancels it
      if (!window.confirm("Cancel your order? Your credits go back to you.")) {
        return;
      }
    } else if (_.isEmpty(cart)) {
      alert("Make a selection!");
      return;
    }

    setIsSubmitting(true);
    onCreateOrder({
      comments,
      cart,
      uid: user.hashid,
    }).finally(() => setIsSubmitting(false));
  };

  // A week left blank on purpose (the holiday menu covers it): the note says
  // where to order instead, like the guests' menu (Marketplace)
  if (!subscriberItems.length && !order) {
    return (
      <>
        {showSubscription && (
          <Subscription user={user} onShowEmailSettings={onShowEmailSettings} />
        )}
        <Title menu={menu} />
        <BakersNote note={menu.subscriberNote} />
        <p className="text-center my-5" data-testid="nothing-on-menu">
          Nothing&apos;s on the menu right now. Check back soon!
        </p>
      </>
    );
  }

  // if editing an order, "give back" credits from the order
  const userCredits = user.credits + orderCredits({ order, items: menu.items });
  if (userCredits < 1) {
    // Must buy credits!
    return (
      <>
        {showSubscription && (
          <Subscription
            user={user}
            showBuyMoreButton={false}
            onShowEmailSettings={onShowEmailSettings}
          />
        )}
        <p className="my-2 text-center">
          Buy credits then trade them for yummy things!
        </p>
        <BuyCredits user={user} />

        <h5 className="mt-5">Preview of current menu</h5>
        <Items items={subscriberItems} />
      </>
    );
  }

  const { subscriberNote, isCurrent } = menu;
  const menuClosed = allClosed(menu);
  const insufficientCredits = total.credits > userCredits;
  return (
    <>
      {showSubscription && (
        <Subscription user={user} onShowEmailSettings={onShowEmailSettings} />
      )}

      {/* if low, show nag to buy credits*/}
      {(userCredits < 4 || insufficientCredits) && <BuyCredits user={user} />}

      <Title menu={menu} />

      <BakersNote note={subscriberNote} />

      <h5>Menu</h5>
      <Items items={subscriberItems} onAddToCart={addToCart} />

      <SkipNote />

      {payItForward && (
        <PayItForward
          {...payItForward}
          onAddToCart={addToCart}
          disabled={menuClosed}
        />
      )}

      <h5>Feedback, Comments & Special Requests</h5>
      <div className="row mt-2 mb-3">
        <div className="col">
          <textarea
            style={{ minHeight: 120 }}
            placeholder="We'd love to hear your feedback on previous order or any comments/special requests you may have"
            defaultValue={comments ?? undefined}
            onChange={(e) => setComments(e.target.value)}
            className="form-control"
            disabled={menuClosed}
          />
        </div>
      </div>
      <Cart {...{ cart, menu, rmCartItem, removedItems }} />
      <div className="row mt-2 mb-3">
        <div className="col">
          <SubmitButton
            onClick={handleCreateOrder}
            status={{
              isCurrent,
              menuClosed,
              insufficientCredits,
              isEditing: !!order,
              cancelling,
              isSubmitting,
            }}
          />
        </div>
      </div>
      <FeedbackForm />
    </>
  );
}

type SubmitStatus = {
  isCurrent: boolean;
  menuClosed: boolean;
  insufficientCredits: boolean;
  isEditing: boolean;
  cancelling?: boolean;
  isSubmitting: boolean;
};

type ButtonText = { disabled: boolean; title?: string; text: string };

function buttonText({
  isCurrent,
  menuClosed,
  insufficientCredits,
  isEditing,
  cancelling = false,
  isSubmitting,
}: SubmitStatus): ButtonText {
  const no = (text: string, title: string) => ({ disabled: true, title, text });
  if (isSubmitting) {
    return no("Submitting…", "Your order is being submitted");
  }
  if (!isCurrent) {
    return no(
      "Old menu",
      "This is not the current menu; you cannot submit an order."
    );
  }
  if (menuClosed) {
    return no("Ordering closed", "Ordering for this menu is closed");
  }
  if (cancelling) {
    return { disabled: false, title: undefined, text: "Cancel Order" };
  }
  if (insufficientCredits) {
    return no(
      "Buy more credits :)",
      "You don't have enough credits to cover your cart."
    );
  }
  const text = isEditing ? "Update Order" : "Submit Order";
  return { disabled: false, title: undefined, text };
}

function SubmitButton({
  onClick,
  status,
}: {
  onClick: () => void;
  status: SubmitStatus;
}) {
  const { disabled, title, text } = buttonText(status);
  return (
    <button
      {...{ onClick, disabled, title }}
      className="btn btn-primary btn-lg btn-block"
      type="submit"
    >
      {text}
    </button>
  );
}
