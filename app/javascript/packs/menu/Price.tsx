import React from "react";
import accounting from "accounting";
import pluralize from "pluralize";
import _ from "lodash";

import { usePriceContext } from "./Contexts";

type PriceProps = {
  price?: number | null;
  credits?: number;
  stripeChargeAmount?: number | null;
  // a placed order's credits (Order#credits_used): with a card charge too,
  // a holiday order paid with "Apply credits"
  creditsUsed?: number;
};

function Format({
  price,
  credits = 1,
  stripeChargeAmount,
  creditsUsed,
}: PriceProps) {
  const { showCredits } = usePriceContext();

  if (creditsUsed && !_.isNil(stripeChargeAmount)) {
    return `${pluralize("credit", creditsUsed, true)} + ${accounting.formatMoney(stripeChargeAmount)} on card`;
  }

  if (!_.isNil(stripeChargeAmount)) {
    return accounting.formatMoney(stripeChargeAmount);
  }

  if (showCredits || creditsUsed) {
    return pluralize("credit", creditsUsed || credits, true);
  }
  return accounting.formatMoney(price || 0);
}

export default function Price(props: PriceProps) {
  return (
    <div className="price my-2">
      <Format {...props} />
    </div>
  );
}
