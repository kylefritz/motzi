import React from "react";
import pluralize from "pluralize";
import { formatMoney } from "../../lib/money";

import type { CreditSplit } from "./creditSplit";

type ApplyCreditsProps = {
  checked: boolean;
  onChange: (checked: boolean) => void;
  balance: number;
  // the cart split between credits and card while checked, else null
  split: CreditSplit | null;
  // what goes on the card (with any tip)
  cardTotal: number;
  disabled?: boolean;
};

// "Apply credits" at holiday checkout: a member's credits pay for the
// subscriber breads in their cart, and the card pays for the rest. Shown only
// when they have credits and something in the cart credits can pay for.
export default function ApplyCredits({
  checked,
  onChange,
  balance,
  split,
  cardTotal,
  disabled,
}: ApplyCreditsProps) {
  return (
    <div
      className="card my-3"
      data-testid="apply-credits"
      data-whats-new="holiday-apply-credits"
    >
      <div className="card-body py-3">
        <div className="form-check">
          <input
            type="checkbox"
            className="form-check-input"
            id="apply-credits"
            checked={checked}
            onChange={(e) => onChange(e.target.checked)}
            disabled={disabled}
          />
          <label className="form-check-label" htmlFor="apply-credits">
            <strong>Apply credits</strong>{" "}
            <small className="text-muted">
              (you have {pluralize("credit", balance, true)})
            </small>
          </label>
        </div>
        {split ? (
          <ul className="list-unstyled mb-0 mt-2" data-testid="credit-split">
            <li>
              <strong>{pluralize("credit", split.creditsApplied, true)}</strong>{" "}
              applied
            </li>
            <li>
              {split.cardCart.length ? (
                <>
                  <strong>{formatMoney(cardTotal)}</strong> on card
                </>
              ) : (
                "Nothing on your card"
              )}
            </li>
          </ul>
        ) : (
          <small className="d-block text-muted mt-1">
            Credits pay for the breads you&apos;d get with your subscription.
            The rest goes on your card.
          </small>
        )}
      </div>
    </div>
  );
}
