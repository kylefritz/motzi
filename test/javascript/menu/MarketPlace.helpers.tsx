import React from "react";
import { mock } from "bun:test";
import { render } from "@testing-library/react";

import Marketplace from "menu/Marketplace";
import mockMenuJson, { type MockMenuOptions } from "./mockMenuJson";
import { SettingsContext } from "menu/Contexts";
import type {
  MarketplaceOrderRequest,
  SaveOrder,
} from "../../../app/javascript/types/api";

export default function renderMenu(menuJsonOptions?: MockMenuOptions) {
  window.gon = { stripeApiKey: "no-such-key" };

  const onCreateOrder = mock(
    (_order: MarketplaceOrderRequest): Promise<unknown> => Promise.resolve()
  );

  const utils = render(
    <SettingsContext.Provider value={{}}>
      <Marketplace
        {...mockMenuJson(menuJsonOptions)}
        // checkout only ever sends a MarketplaceOrderRequest
        onCreateOrder={onCreateOrder as SaveOrder}
      />
    </SettingsContext.Provider>
  );

  return { ...utils, onCreateOrder };
}
