import React, { useEffect, useRef, useState } from "react";
import axios from "axios";
import _ from "lodash";

import { reportException } from "../../lib/errorReporter";
import BuilderLayout from "./components/BuilderLayout";
import { ApiContext, BuilderApi, BuilderMenu, Notice } from "./Context";
import { sortMenuItems } from "./lib/summary";
import { Loading } from "./components/ui";
import type {
  AdminCopySourcesResponse,
  AdminItem,
  AdminItemsResponse,
} from "../../types/api";

const menuId = _.get(location.pathname.match(/menus\/(\d+)/), 1) as
  string | undefined;

export type SaveState = "idle" | "saving" | "saved";

// How the menu on screen catches up with the server after a write:
//   response: the endpoint answers with the whole builder JSON
//   reload:   it doesn't, and makes something the builder can't guess (an id)
//   none:     the change already on screen is exactly what was saved
type Sync = "response" | "reload" | "none";

type Job = {
  /** Shown at once, before the server answers */
  optimistic?: (menu: BuilderMenu) => BuilderMenu;
  run: () => Promise<{ data: unknown }>;
  sync: Sync;
  /** The caller shows the error itself (a form, a row): no banner, no reload */
  quiet?: boolean;
};

const SAVE_FAILED = "Couldn't save that. Reloaded the menu.";

export default function MenuBuilder() {
  const [menu, setMenu] = useState<BuilderMenu | null>(null);
  const [allItems, setAllItems] = useState<AdminItem[] | null>(null);
  const [copySources, setCopySources] =
    useState<AdminCopySourcesResponse | null>(null);
  const [error, setError] = useState<string | undefined>();
  const [saveState, setSaveState] = useState<SaveState>("idle");
  const [banner, setBanner] = useState<string | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [highlightId, setHighlightId] = useState<number | null>(null);

  // The request queue. One request at a time, in the order the changes were
  // made; when it empties, the screen is set from the server once.
  const chain = useRef<Promise<unknown>>(Promise.resolve());
  const queue = useRef({
    outstanding: 0,
    failed: false,
    // a refused write whose caller shows the error itself: not "Saved"
    refused: false,
    needsReload: false,
    response: null as BuilderMenu | null,
  });

  function loadMenu() {
    return axios
      .get<BuilderMenu>(`/admin/menus/${menuId}/menu_builder.json`)
      .then(({ data: menu }) => {
        setMenu(menu);
        setError(undefined);
      })
      .catch((error) => {
        console.error("cant load menu", error);
        reportException(error, { kind: "builder" });
        setError("We can't load the menu");
      });
  }

  function drain() {
    const { failed, refused, needsReload, response } = queue.current;
    queue.current = {
      outstanding: 0,
      failed: false,
      refused: false,
      needsReload: false,
      response: null,
    };
    if (failed) {
      // roll back to what the server has
      setBanner(SAVE_FAILED);
      setSaveState("idle");
      loadMenu();
      return;
    }
    if (needsReload) {
      loadMenu();
    } else if (response) {
      setMenu(response);
    }
    setSaveState(refused ? "idle" : "saved");
  }

  function enqueue<T = unknown>(job: Job): Promise<T> {
    const { optimistic } = job;
    if (optimistic) {
      setMenu((current) => (current ? optimistic(current) : current));
    }
    queue.current.outstanding += 1;
    setSaveState("saving");
    setBanner(null);

    const result = chain.current.then(job.run);
    chain.current = result
      .then(
        ({ data }) => {
          if (job.sync === "response") {
            queue.current.response = data as BuilderMenu;
            queue.current.needsReload = false;
          } else if (job.sync === "reload" || queue.current.response) {
            // "none" on top of a response that isn't on screen yet: that
            // response doesn't have this change, so ask again
            queue.current.needsReload = true;
          }
        },
        (error) => {
          console.error("builder save failed", error);
          if (job.quiet) {
            queue.current.refused = true;
            return;
          }
          reportException(error, { kind: "builder" });
          queue.current.failed = true;
        }
      )
      .then(() => {
        queue.current.outstanding -= 1;
        if (queue.current.outstanding === 0) drain();
      });
    const answer = result.then(({ data }) => data as T);
    // A failure is handled above (banner and reload), so a caller that
    // doesn't chain on this promise never leaves an unhandled rejection.
    answer.catch(() => {});
    return answer;
  }

  function updateItem(
    menuItemId: number,
    change: (
      item: BuilderMenu["menuItems"][number]
    ) => BuilderMenu["menuItems"][number]
  ) {
    return (current: BuilderMenu): BuilderMenu => ({
      ...current,
      menuItems: sortMenuItems(
        current.menuItems.map((item) =>
          item.menuItemId === menuItemId ? change(item) : item
        )
      ),
    });
  }

  const api: BuilderApi = {
    menuItem: {
      add: (menuItem) => {
        const json = { ...menuItem, menuId };
        console.log("add menu item", json);
        return enqueue<BuilderMenu>({
          run: () => axios.post(`/admin/menus/${menuId}/menu_item.json`, json),
          sync: "response",
          quiet: true,
        });
      },

      create: (form) => {
        console.log("create item and add it", form.get("name"));
        return enqueue<BuilderMenu>({
          run: () =>
            axios.post(`/admin/menus/${menuId}/create_item.json`, form),
          sync: "response",
          quiet: true,
        }).then((menu) => {
          // the new item joins the picker's list
          const added = menu.menuItems.find(
            (item) => item.menuItemId === menu.addedMenuItemId
          );
          if (added) {
            setAllItems((items) => [
              ...(items || []).filter((item) => item.id !== added.itemId),
              {
                id: added.itemId,
                name: added.name,
                description: added.description,
                imagePath: added.image ?? null,
                price: added.price,
                credits: added.credits,
              },
            ]);
          }
          return menu;
        });
      },

      remove: (itemId) => {
        console.log("remove menu item", itemId);
        return enqueue<BuilderMenu>({
          optimistic: (current) => ({
            ...current,
            menuItems: current.menuItems.filter(
              (item) => item.itemId !== itemId
            ),
          }),
          run: () =>
            axios.post(`/admin/menus/${menuId}/remove_menu_item.json`, {
              itemId,
            }),
          sync: "response",
        });
      },

      clearAll: () => {
        console.log("remove all menu items");
        return enqueue<BuilderMenu>({
          optimistic: (current) => ({ ...current, menuItems: [] }),
          run: () =>
            axios.post(`/admin/menus/${menuId}/remove_menu_items.json`),
          sync: "response",
        });
      },

      update: (menuItemId, json) => {
        console.log("update menu item", json);
        return enqueue({
          optimistic: updateItem(menuItemId, (item) => ({ ...item, ...json })),
          run: () => axios.patch(`/admin/menu_items/${menuItemId}.json`, json),
          sync: "none",
        });
      },

      reorder: (changes) => {
        console.log("reorder menu items", changes);
        const orders = new Map(
          changes.map((change) => [change.menuItemId, change.sortOrder])
        );
        return Promise.all(
          changes.map(({ menuItemId, sortOrder }, index) =>
            enqueue({
              // the whole new order shows with the first request
              optimistic:
                index === 0
                  ? (current) => ({
                      ...current,
                      menuItems: sortMenuItems(
                        current.menuItems.map((item) => ({
                          ...item,
                          sortOrder:
                            orders.get(item.menuItemId) ?? item.sortOrder,
                        }))
                      ),
                    })
                  : undefined,
              run: () =>
                axios.patch(`/admin/menu_items/${menuItemId}.json`, {
                  sortOrder,
                }),
              sync: "none",
            })
          )
        );
      },
    },
    item: {
      // the item's stock, shared by every menu it's on
      setStock: (itemId, stock) => {
        console.log("set item stock", itemId, stock);
        return enqueue<BuilderMenu>({
          optimistic: (current) => ({
            ...current,
            menuItems: current.menuItems.map((item) =>
              item.itemId === itemId ? { ...item, stock } : item
            ),
          }),
          run: () =>
            axios.patch(`/admin/menus/${menuId}/item_stock.json`, {
              itemId,
              stock,
            }),
          sync: "response",
        });
      },
    },
    pickupDay: {
      add: (pickupDay) => {
        const json = { ...pickupDay, menuId };
        console.log("add pickupDay", json);
        return enqueue({
          run: () => axios.post("/admin/pickup_days.json", json),
          sync: "reload",
          quiet: true,
        });
      },

      update: (pickupDayId, pickupDay) => {
        const json = { ...pickupDay };
        console.log("update pickupDay", pickupDayId, json);
        return enqueue({
          run: () =>
            axios.patch(`/admin/pickup_days/${pickupDayId}.json`, json),
          sync: "reload",
          quiet: true,
        });
      },

      remove: (pickupDayId) => {
        console.log("rm pickupDay", pickupDayId);
        // Not shown until the server agrees: it refuses (422) when members
        // have already ordered for the day.
        return enqueue({
          run: () => axios.delete(`/admin/pickup_days/${pickupDayId}.json`),
          sync: "reload",
          quiet: true,
        });
      },
    },
    menuItemPickupDay: {
      add: ({ menuItemId, pickupDayId }) => {
        const json = { menuItemId, pickupDayId };

        console.log("add MenuItem PickupDay", json);
        return enqueue({
          optimistic: (current) => {
            const day = current.pickupDays.find((d) => d.id === pickupDayId);
            if (!day) return current;
            return updateItem(menuItemId, (item) => ({
              ...item,
              pickupDays: [
                ...item.pickupDays,
                // id 0 until the reload brings the real row
                {
                  id: 0,
                  pickupDayId,
                  pickupAt: day.pickupAt,
                  orderDeadlineAt: day.orderDeadlineAt,
                  limit: null,
                },
              ],
            }))(current);
          },
          run: () => axios.post("/admin/menu_item_pickup_days.json", json),
          sync: "reload",
        });
      },

      remove: ({ menuItemId, pickupDayId }) => {
        const json = { menuItemId, pickupDayId };
        console.log("remove MenuItem PickupDay", json);
        return enqueue({
          optimistic: updateItem(menuItemId, (item) => ({
            ...item,
            pickupDays: item.pickupDays.filter(
              (day) => day.pickupDayId !== pickupDayId
            ),
          })),
          run: () =>
            axios.post(
              `/admin/menus/${menuId}/remove_menu_item_pickup_day.json`,
              json
            ),
          sync: "response",
        });
      },

      updateLimit: ({ id, limit }) => {
        const json = { limit };

        console.log("update MenuItem PickupDay", json);
        return enqueue({
          optimistic: (current) => ({
            ...current,
            menuItems: current.menuItems.map((item) => ({
              ...item,
              pickupDays: item.pickupDays.map((day) =>
                day.id === id ? { ...day, limit } : day
              ),
            })),
          }),
          run: () =>
            axios.patch(`/admin/menu_item_pickup_days/${id}.json`, json),
          sync: "none",
        });
      },
    },
    notify: setNotice,
    highlight: (menuItemId) => {
      setHighlightId(menuItemId);
      if (menuItemId === null) return;
      // long enough for the row's fade; then a re-render won't replay it
      setTimeout(
        () => setHighlightId((id) => (id === menuItemId ? null : id)),
        3000
      );
    },
  };

  useEffect(() => {
    loadMenu();

    // load items
    // TODO: why side load? add to menu request?
    axios
      .get<AdminItemsResponse>(`/admin/items.json`)
      .then(({ data: { items } }) => {
        setAllItems(items);
      })
      .catch((error) => {
        console.error("cant load items", error);
        reportException(error, { kind: "builder" });
        setError("We can't load the  items");
      });

    // Menus to copy from: once per page, not with every edit. The builder
    // works without them, so a failure only empties that list.
    axios
      .get<AdminCopySourcesResponse>(`/admin/menus/${menuId}/copy_sources.json`)
      .then(({ data }) => setCopySources(data))
      .catch((error) => {
        console.error("cant load menus to copy from", error);
        reportException(error, { kind: "builder" });
        setCopySources({ menus: [], suggestedId: null });
      });
  }, []);

  if (error) {
    return <h2>{error} :(</h2>;
  }
  if (!allItems || !menu) {
    return <Loading>Loading the menu…</Loading>;
  }

  return (
    <ApiContext.Provider value={api}>
      <BuilderLayout
        {...{
          menu,
          allItems,
          copySources,
          saveState,
          banner,
          notice,
          highlightId,
        }}
        onDismissBanner={() => setBanner(null)}
      />
    </ApiContext.Provider>
  );
}
