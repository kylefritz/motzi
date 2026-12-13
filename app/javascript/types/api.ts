// Convenience types built on top of the generated schema responses.
// Source of truth: test/schemas/*.json (via bin/generate_schema_types).

import type {
  AdminCopySourcesResponse,
  AdminItemsResponse,
  AdminMenuBuilderResponse,
  CreditItemResponse,
  ErrorEventRequest,
  MenuResponse,
  PreorderResponse,
} from "./api.generated";

export type {
  AdminCopySourcesResponse,
  AdminItemsResponse,
  AdminMenuBuilderResponse,
  CreditItemResponse,
  ErrorEventRequest,
  MenuResponse,
  PreorderResponse,
};

// Pizza night pre-orders (#449)
export type PreorderMenu = NonNullable<PreorderResponse["menu"]>;
export type PreorderPickupDay = PreorderResponse["pickupDays"][number];
export type PreorderSlot = PreorderPickupDay["slots"][number];
export type PreorderModifier = PreorderResponse["modifiers"][number];
export type PreorderItem = PreorderResponse["items"][number];
export type PlacedPreorder = NonNullable<PreorderResponse["placedOrder"]>;
export type MyPreorder = PreorderResponse["myOrders"][number];
export type PreorderCartLine = {
  itemId: number;
  quantity: number;
  pickupDayId: number;
  modifierIds: number[];
};

export type Menu = MenuResponse["menu"];
export type MenuPickupDay = Menu["pickupDays"][number];
export type MenuItem = Menu["items"][number];
export type MenuItemPickupDay = MenuItem["pickupDays"][number];
export type CreditBundle = MenuResponse["bundles"][number];
export type MenuUser = NonNullable<MenuResponse["user"]>;
export type MenuOrder = NonNullable<MenuResponse["order"]>;
export type MenuOrderItem = MenuOrder["items"][number];

// Pay-it-forward items are added without a pickupDayId; the server assigns
// them to the menu's first pickup day.
export type CartItem = Pick<MenuOrderItem, "itemId" | "quantity"> &
  Partial<Pick<MenuOrderItem, "pickupDayId" | "day" | "pickupAt">>;

export type AdminPickupDay = AdminMenuBuilderResponse["pickupDays"][number];
export type AdminMenuItem = AdminMenuBuilderResponse["menuItems"][number];
export type AdminMenuItemPickupDay = AdminMenuItem["pickupDays"][number];
export type AdminItem = AdminItemsResponse["items"][number];
export type AdminCopySource = AdminCopySourcesResponse["menus"][number];

export type MenuOrderRequest = {
  uid?: string | null;
  comments?: string | null;
  cart: CartItem[];
};

// How a card payment reaches the server (#412): a ConfirmationToken from
// Stripe.js, or, after 3D Secure, the PaymentIntent the server created for
// it. Empty for a $0 order.
export type PaymentSubmission = {
  confirmationTokenId?: string;
  paymentIntentId?: string;
};

// The server's reply when a card needs 3D Secure; nothing was saved yet.
export type RequiresActionResponse = {
  requiresAction: true;
  clientSecret: string;
};

// The server's reply when the payment is still processing; the order (or
// credits) is recorded once it succeeds.
export type PendingResponse = {
  pending: true;
  message: string;
};

export type MarketplaceOrderRequest = MenuOrderRequest &
  PaymentSubmission & {
    email: string;
    firstName: string;
    lastName: string;
    phone: string;
    mailingList?: boolean;
    price: number;
  };

// A signed-in member's holiday order with "Apply credits": credits pay for
// the subscriber items, the card (price) for the rest. No email: the server
// uses the signed-in member, and refuses the order if its split of the cart
// no longer comes to creditsApplied.
export type ApplyCreditsOrderRequest = MenuOrderRequest &
  PaymentSubmission & {
    price: number;
    applyCredits: true;
    creditsApplied: number;
  } & Partial<CompFields>;

// Spending a comp link (CompLink) at checkout: the comp pays first (on the
// bakery's menus only for Motzi's own items), the card (price) the rest. No
// email: only the member the link was given to may spend it. The server
// refuses the order if the comp it works out isn't compApplied.
export type CompFields = {
  useComp: true;
  compApplied: number;
};
export type CompOrderRequest = MenuOrderRequest &
  PaymentSubmission &
  CompFields & {
    price: number;
  };

// Changing a pizza order (#489): the whole new cart, or an empty one to
// cancel. Never charges a card.
export type PreorderEditRequest = {
  uid?: string;
  cart: PreorderCartLine[];
  pickupSlotAt?: string;
  comments?: string | null;
};

// Saves an order (App.handleCreateOrder). throwErrors: reject with the
// server's message instead of an alert, for a form that shows it inline.
export type SaveOrderOptions = { throwErrors?: boolean };
export type OrderRequest =
  | MenuOrderRequest
  | MarketplaceOrderRequest
  | ApplyCreditsOrderRequest
  | CompOrderRequest;
export type SaveOrder = (
  order: OrderRequest,
  options?: SaveOrderOptions
) => Promise<unknown>;

export type CreditPurchaseRequest = PaymentSubmission & {
  uid?: string | null;
  price: number;
  credits: number;
  breadsPerWeek: number;
};

/** A row from GET /admin/users/search.json (UserSearch) */
export type AdminUserSearchResult = {
  id: number;
  name: string;
  email: string;
  additionalEmail: string | null;
  creditBalance: number;
  receiveWeeklyMenu: boolean;
  lastOrderAt: string | null;
  lastMenuName: string | null;
  recentOrders: number;
};

export type AdminCreditItemRequest = {
  memo: string;
  quantity: number;
  userId: number;
  // email the member what was added and their new balance
  notifyMember: boolean;
};
