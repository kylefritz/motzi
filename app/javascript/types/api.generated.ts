// This file is auto-generated from test/schemas/*.json.
// Run `bin/generate_schema_types` to update.

export type AdminCopySourcesResponse = {
  menus: Array<{
    id: number;
    name: string;
    weekId: string;
    pickupDaysLabel: string;
    itemCount: number;
  }>;
  suggestedId: number | null;
};

export type AdminItemsResponse = {
  items: Array<{
    id: number;
    name: string;
    description: string;
    price: number;
    credits: number;
    imagePath: null | string;
  }>;
};

export type AdminMenuBuilderResponse = {
  id: number;
  orderingDeadlineText: string;
  leadtimeHours: number | null;
  weekId: string;
  defaultPickupDate: string;
  addedMenuItemId: number | null;
  recentMenus: Array<{
    id: number;
    name: string;
    weekId: string;
    pickupDaysLabel: string;
  }>;
  pickupDays: Array<{
    id: number;
    pickupAt: string;
    orderDeadlineAt: string;
    debug?: string;
    deadlineText?: string;
  }>;
  menuItems: Array<{
    menuItemId: number;
    itemId: number;
    name: string;
    description: string;
    price: number;
    credits: number;
    image?: null | string;
    subscriber: boolean;
    marketplace: boolean;
    payWhatYouCan: boolean;
    sortOrder: number | null;
    limitType: "day" | "week";
    weeklyLimit: number | null;
    orderedCount: number;
    stock: number | null;
    stockLeft: number | null;
    pickupDays: Array<{
      id: number;
      pickupDayId: number;
      pickupAt: string;
      orderDeadlineAt: string;
      limit: number | null;
      debug?: string;
      deadlineText?: string;
    }>;
  }>;
};

export type CreditItemResponse = {
  creditItem: {
    id: number;
    stripeChargeId: string;
    stripeReceiptUrl: null | string;
    memo: null | string;
    quantity: number;
    userId: number;
  };
};

export type ErrorEventRequest = {
  error_class: string;
  message: string;
  stack: string;
  url: string;
  context?: Record<string, unknown>;
};

export type MenuResponse = {
  menu: {
    id: number;
    name: string;
    menuNote: null | string;
    subscriberNote: string;
    isCurrent: boolean;
    orderingDeadlineText: string;
    enablePayWhatYouCan: boolean;
    payWhatYouCanHtml: string;
    pickupDays: Array<{
      id: number;
      pickupAt: string;
      orderDeadlineAt: string;
      debug?: string;
    }>;
    items: Array<{
      id: number;
      name: string;
      description: string;
      price: number;
      credits: number;
      image?: null | string;
      subscriber: boolean;
      marketplace: boolean;
      payWhatYouCan: boolean;
      pickupDays: Array<{
        id: number;
        pickupAt: string;
        orderDeadlineAt: string;
        debug?: string;
        remaining: number;
      }>;
    }>;
  };
  user: {
    id: number;
    email: string;
    name: string;
    hashid: string;
    credits: number;
    breadsPerWeek: number;
    receiveWeeklyMenu: boolean;
    receiveHaventOrderedReminder: boolean;
    receiveDayOfReminder: boolean;
    compBalance: number;
  } | null;
  order: {
    items: Array<{
      itemId: number;
      quantity: number;
      day: string;
      pickupDayId: number;
      pickupAt: string;
      paidWithCredits: boolean;
    }>;
    id: number;
    comments: string | null;
    stripeReceiptUrl?: string | null;
    stripeChargeAmount?: number | null;
    creditsUsed: number;
    compAmount: number;
  } | null;
  bundles: Array<{
    name: string;
    description: string | null;
    price: number;
    credits: number;
    breadsPerWeek: number;
  }>;
  holidayMenu: {
    id: number;
    name: string;
    menuNote: null | string;
    subscriberNote: string;
    isCurrent: boolean;
    orderingDeadlineText: string;
    enablePayWhatYouCan: boolean;
    payWhatYouCanHtml: string;
    pickupDays: Array<{
      id: number;
      pickupAt: string;
      orderDeadlineAt: string;
      debug?: string;
    }>;
    items: Array<{
      id: number;
      name: string;
      description: string;
      price: number;
      credits: number;
      image?: null | string;
      subscriber: boolean;
      marketplace: boolean;
      payWhatYouCan: boolean;
      pickupDays: Array<{
        id: number;
        pickupAt: string;
        orderDeadlineAt: string;
        debug?: string;
        remaining: number;
      }>;
    }>;
  } | null;
  holidayOrder: {
    items: Array<{
      itemId: number;
      quantity: number;
      day: string;
      pickupDayId: number;
      pickupAt: string;
      paidWithCredits: boolean;
    }>;
    id: number;
    comments: string | null;
    stripeReceiptUrl?: string | null;
    stripeChargeAmount?: number | null;
    creditsUsed: number;
    compAmount: number;
  } | null;
};

export type OrderErrorResponse = {
  message: string;
};

export type PreorderResponse = {
  menu: {
    id: number;
    name: string;
    menuNote: null | string;
    opensAt: null | string;
    maxPerOrder: null | number;
    isCurrent: boolean;
    notOpenYet: boolean;
    orderingClosed: boolean;
    orderingStatus: "opens_with_weekly_menu" | "open" | "closed";
    adminCanOrder: boolean;
    inService: boolean;
    serviceNote: null | string;
    serviceCutoffMinutes: number;
  } | null;
  pickupDays: Array<{
    id: number;
    pickupAt: string;
    pickupEndAt: null | string;
    orderDeadlineAt: string;
    slots: Array<{
      at: string;
      remaining: number;
      bookable: boolean;
      closesAt: null | string;
    }>;
    slotMinutes: null | number;
    slotCapacity: null | number;
    orderingClosed: boolean;
    inService: boolean;
  }>;
  modifiers: Array<{
    id: number;
    name: string;
    price: number;
    remaining: null | number;
    available: boolean;
    limitPeriod: null | "night" | "week";
    limit: null | number;
    pickupDays: Array<{
      id: number;
      remaining: null | number;
    }>;
  }>;
  items: Array<{
    id: number;
    name: string;
    description: null | string;
    price: number;
    credits: number;
    creditValue: null | number;
    vegan: boolean;
    available: boolean;
    image: null | string;
    modifierIds: Array<number>;
    pickupDays: Array<{
      id: number;
      remaining: null | number;
    }>;
  }>;
  myOrders: Array<{
    id: number;
    pickupSlotAt: null | string;
    comments: null | string;
    stripeChargeAmount: null | number;
    compAmount: number;
    pickupDayId: null | number;
    paidWith: "credits" | "card" | "comp";
    credits: number;
    items: Array<{
      name: string;
      itemId: number;
      quantity: number;
      price: number;
      modifierIds: Array<number>;
    }>;
    editable: boolean;
    cancellable: boolean;
    editableUntil: null | string;
  }>;
  member: {
    firstName: null | string;
    email: string;
    hasPhone: boolean;
    credits: number;
    canPayWithCredits: boolean;
    freePizza: boolean;
    compBalance: number;
  } | null;
  placedOrder: {
    id: number;
    pickupSlotAt: null | string;
    comments: null | string;
    stripeReceiptUrl: null | string;
    stripeChargeAmount: null | number;
    compAmount: number;
    email: string;
    items: Array<{
      name: string;
      quantity: number;
      price: number;
      credits: number;
    }>;
    paidWith: "credits" | "card" | "comp";
    credits: number;
    editableUntil: null | string;
  } | null;
  cancelledOrderId: null | number;
  contactEmail: string;
  logo: string;
};
