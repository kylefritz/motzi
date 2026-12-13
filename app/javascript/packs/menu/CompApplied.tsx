import React from "react";
import { formatMoney } from "accounting";

type CompAppliedProps = {
  // comp link dollars left to spend
  balance: number;
  // what this order spends of it
  comp: number;
  // what goes on the card (with any tip)
  cardTotal: number;
  // pizza: the comp can pay for everything; the bakery: only Motzi's items
  pizza?: boolean;
};

// A comp link (CompLink) at checkout: it comes off first, and the card pays
// the rest. Always on when the member has one; the server checks the amount.
export default function CompApplied({
  balance,
  comp,
  cardTotal,
  pizza = false,
}: CompAppliedProps) {
  const left = Math.max(0, Math.round((balance - comp) * 100) / 100);
  return (
    <div
      className="card my-3"
      data-testid="comp-applied"
      data-whats-new="comp-link-checkout"
    >
      <div className="card-body py-3">
        <ul className="list-unstyled mb-0">
          <li>
            <strong>{formatMoney(comp)}</strong> from your comp
            {left > 0 && (
              <small className="text-muted">
                {" "}
                ({formatMoney(left)} left for next time)
              </small>
            )}
          </li>
          <li>
            {cardTotal > 0 ? (
              <>
                <strong>{formatMoney(cardTotal)}</strong> on card
              </>
            ) : (
              "Nothing on your card"
            )}
          </li>
        </ul>
        {!pizza && (
          <small className="d-block text-muted mt-1">
            Your comp covers what we bake. Things from other makers go on your
            card.
          </small>
        )}
      </div>
    </div>
  );
}
