import React, { useContext } from "react";
import type { AdminMenuBuilderResponse, AdminMenuItem } from "../../types/api";

export type BuilderMenu = AdminMenuBuilderResponse;

export type MenuItemAddPayload = {
  itemId: number;
  subscriber: boolean;
  marketplace: boolean;
  payWhatYouCan: boolean;
  pickupDayIds: number[];
  // Only sent when putting back an item that was just removed (Undo)
  limits?: Record<string, number>;
  limitType?: "day" | "week";
  weeklyLimit?: number;
  sortOrder?: number;
};

export type MenuItemUpdatePayload = {
  subscriber?: boolean;
  marketplace?: boolean;
  payWhatYouCan?: boolean;
  sortOrder?: number | null;
  limitType?: "day" | "week";
  weeklyLimit?: number | null;
};

export type PickupDayPayload = {
  pickupAt: string;
  orderDeadlineAt: string;
};

type MenuItemPickupDayPayload = {
  menuItemId: number;
  pickupDayId: number;
};

type MenuItemPickupDayUpdatePayload = {
  id: number;
  limit: number | null;
};

/** The line under the add bar: what just happened, and a way back. */
export type Notice = {
  kind: "ok" | "error";
  text: string;
  undo?: () => void;
};

// Every write goes through one queue in Builder.tsx: the change shows at
// once, requests go out one at a time in order, and a failed save reloads the
// menu. Each call resolves (or rejects) when its own request finishes.
export type BuilderApi = {
  menuItem: {
    add: (payload: MenuItemAddPayload) => Promise<BuilderMenu>;
    /** Multipart: a brand-new item (with its photo) plus the add options */
    create: (form: FormData) => Promise<BuilderMenu>;
    remove: (itemId: number) => Promise<BuilderMenu>;
    clearAll: () => Promise<BuilderMenu>;
    update: (
      menuItemId: number,
      json: MenuItemUpdatePayload
    ) => Promise<unknown>;
    reorder: (
      changes: Array<{ menuItemId: number; sortOrder: number }>
    ) => Promise<unknown>;
  };
  item: {
    /** The item's stock across every menu; null clears it */
    setStock: (itemId: number, stock: number | null) => Promise<BuilderMenu>;
  };
  pickupDay: {
    add: (pickupDay: PickupDayPayload) => Promise<unknown>;
    remove: (pickupDayId: number) => Promise<unknown>;
    update: (
      pickupDayId: number,
      pickupDay: PickupDayPayload
    ) => Promise<unknown>;
  };
  menuItemPickupDay: {
    add: (payload: MenuItemPickupDayPayload) => Promise<unknown>;
    remove: (payload: MenuItemPickupDayPayload) => Promise<unknown>;
    updateLimit: (payload: MenuItemPickupDayUpdatePayload) => Promise<unknown>;
  };
  notify: (notice: Notice | null) => void;
  /** Scroll to a row and flash it (after an add) */
  highlight: (menuItemId: number | null) => void;
};

const ApiContext = React.createContext<BuilderApi | null>(null);

export { ApiContext };

export function useApi(): BuilderApi {
  const api = useContext(ApiContext);
  if (!api) {
    throw new Error("ApiContext is missing");
  }
  return api;
}

/** What it takes to put a removed item back just as it was. */
export function readdPayload(item: AdminMenuItem): MenuItemAddPayload {
  const limits: Record<string, number> = {};
  item.pickupDays.forEach((day) => {
    if (day.limit !== null) limits[String(day.pickupDayId)] = day.limit;
  });
  return {
    itemId: item.itemId,
    subscriber: item.subscriber,
    marketplace: item.marketplace,
    payWhatYouCan: item.payWhatYouCan,
    pickupDayIds: item.pickupDays.map((day) => day.pickupDayId),
    limits,
    limitType: item.limitType,
    ...(item.weeklyLimit === null ? {} : { weeklyLimit: item.weeklyLimit }),
    ...(item.sortOrder === null ? {} : { sortOrder: item.sortOrder }),
  };
}
