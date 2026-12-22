import React, { useState, useEffect, useRef } from "react";
import axios from "axios";
import _ from "lodash";
import { reportException } from "../../lib/errorReporter";
import { httpErrorContext } from "../../lib/httpErrorContext";
import { reloadIfStale } from "../../lib/staleRelease";
import { isPending, isRequiresAction } from "../buy/Card";

import { DayContext, SettingsContext } from "./Contexts";
import Layout from "./Layout";
import MenuTabs from "./MenuTabs";
import PizzaTab from "./PizzaTab";
import type {
  MenuResponse,
  OrderRequest,
  PreorderResponse,
  SaveOrderOptions,
} from "../../types/api";

// Network blips (no response at all) get retried before we report an error
// and give up — members on flaky mobile connections see them regularly.
// An object so tests can zero the delays (like resumeRetry in buy/Card).
export const menuFetchRetry = { delaysMs: [500, 1500] };

// hidden at least this long, a tab refetches the menu when it comes back
const STALE_AFTER_MS = 30 * 60 * 1000;

// The post-back after 3D Secure: the card has been charged, so a failure is
// retried by Card instead of being shown as "couldn't create order".
const isPaidPostBack = (order: OrderRequest) =>
  "paymentIntentId" in order && !!order.paymentIntentId;

type AppProps = {
  // set when the page has a pizza menu to show (#489): its id, from
  // menus/show.html.erb. Only then is /pizza.json fetched.
  pizzaMenuId?: number;
};

export default function App({ pizzaMenuId }: AppProps = {}) {
  const [data, setData] = useState<MenuResponse | null>(null); // expect: menu, user, order
  // undefined while loading; null when there's no pizza menu to show
  const [pizza, setPizza] = useState<PreorderResponse | null | undefined>(
    pizzaMenuId ? undefined : null
  );
  const [error, setError] = useState<string | undefined>();
  const [isEditingOrder, setIsEditingOrder] = useState(false);
  // An empty value ("?uid=") counts as missing, so it isn't sent on.
  const query = new URLSearchParams(location.search);
  const uid = query.get("uid") || undefined;
  const ignoreDeadline = query.get("ignoredeadline") || undefined;
  const tab = query.get("tab") || undefined;

  // Reloading for a new release (#613) cuts off requests still in flight;
  // Safari fails those with "Network Error", which isn't worth reporting.
  const reloading = useRef(false);

  const fetchMenu = () => {
    const params = { uid };
    const id = _.get(location.pathname.match(/menus\/(.*)/), 1);
    const menuPath = id ? `/menus/${id}.json` : "/menu.json";

    const attempt = (tryIndex: number) => {
      axios
        .get<MenuResponse>(menuPath, { params })
        .then(({ data: newData }) => {
          // this tab's code is older than the site's: reload for the new (#613)
          if (reloadIfStale(newData.release)) {
            reloading.current = true;
            return;
          }
          setData(newData); // expect: menu, user, order
        })
        .catch((err) => {
          const delay = menuFetchRetry.delaysMs[tryIndex];
          if (!err.response && delay !== undefined) {
            console.warn("menu fetch failed, retrying", tryIndex + 1, err);
            setTimeout(() => attempt(tryIndex + 1), delay);
            return;
          }
          console.error("cant load menu", err);
          reportException(err, {
            kind: "menu_fetch",
            attempts: tryIndex + 1,
            online: navigator.onLine,
          });
          setError("We can't load the menu");
        });
    };

    attempt(0);
  };

  // Load once on mount; later reloads go through refresh (onRefresh).
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(fetchMenu, []);

  // The Pizza tab (#489). A network blip is retried like the menu's. A failure
  // leaves the tab out rather than the menu; a failed refresh keeps the tab as
  // it was.
  const fetchPizza = () => {
    if (!pizzaMenuId) return;

    const attempt = (tryIndex: number) => {
      axios
        .get<PreorderResponse>("/pizza.json", {
          params: { menu_id: pizzaMenuId, uid },
        })
        .then(({ data: newData }) => setPizza(newData.menu ? newData : null))
        .catch((err) => {
          if (reloading.current) return; // the reloaded page fetches it again
          const delay = menuFetchRetry.delaysMs[tryIndex];
          if (!err.response && delay !== undefined) {
            console.warn("pizza fetch failed, retrying", tryIndex + 1, err);
            setTimeout(() => attempt(tryIndex + 1), delay);
            return;
          }
          console.error("cant load pizza menu", err);
          reportException(err, {
            ...httpErrorContext("pizza_fetch", err),
            attempts: tryIndex + 1,
          });
          setPizza((prev) => (prev === undefined ? null : prev));
        });
    };

    attempt(0);
  };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(fetchPizza, []);

  // A tab that comes back after a long time away refetches the menu, so a
  // deploy in between is noticed (and reloaded) before checkout (#613), and
  // what's left of each item is current.
  useEffect(() => {
    let hiddenAt: number | null = null;
    const onVisibility = () => {
      if (document.visibilityState === "hidden") {
        hiddenAt = Date.now();
      } else if (hiddenAt && Date.now() - hiddenAt >= STALE_AFTER_MS) {
        hiddenAt = null;
        fetchMenu();
      }
    };
    document.addEventListener("visibilitychange", onVisibility);
    return () => document.removeEventListener("visibilitychange", onVisibility);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // After buying credits or a pizza order: the balance shows in the header
  // (from the menu) and in the Pizza tab (its member), so reload both.
  const refresh = () => {
    fetchMenu();
    fetchPizza();
  };

  const handleCreateOrder = (
    order: OrderRequest,
    { throwErrors = false }: SaveOrderOptions = {}
  ) => {
    const orderId = _.get(data, "order.id");

    const method: "put" | "post" = orderId ? "put" : "post";
    const url = orderId ? `/orders/${orderId}.json` : "/orders.json";
    console.debug("saving order", method, url, order);

    return axios({ method, url, data: order })
      .then(({ data: newData }) => {
        if (isRequiresAction(newData) || isPending(newData)) {
          return newData; // Card finishes 3D Secure or says it's processing
        }
        setData(newData); // expect: menu, user, order
        setIsEditingOrder(false);
        console.log("save_order success", newData);
        window.scrollTo(0, 0);
        return newData;
      })
      .catch((err) => {
        const { message } = err.response?.data || {};
        console.error("Couldn't create order", err, err.response?.data);
        reportException(err, httpErrorContext("create_order", err));
        if (isPaidPostBack(order)) {
          throw err; // Card retries it; the customer has already paid
        }
        if (throwErrors) throw new Error(message || String(err));
        window.alert(`Couldn't create order: ${message || err}`);
      });
  };

  const handleCreateHolidayOrder = (
    order: OrderRequest,
    { throwErrors = false }: SaveOrderOptions = {}
  ) => {
    const holidayOrderId = _.get(data, "holidayOrder.id");
    const method: "put" | "post" = holidayOrderId ? "put" : "post";
    const url = holidayOrderId
      ? `/orders/${holidayOrderId}.json`
      : "/orders.json";
    const orderWithMenu = holidayMenu
      ? { ...order, menu_id: holidayMenu.id }
      : order;
    console.debug("saving holiday order", method, url, orderWithMenu);

    return axios({ method, url, data: orderWithMenu })
      .then(({ data: newData }) => {
        if (isRequiresAction(newData) || isPending(newData)) {
          return newData; // Card finishes 3D Secure or says it's processing
        }
        setData(newData);
        console.log("save_holiday_order success", newData);
        window.scrollTo(0, 0);
        return newData;
      })
      .catch((err) => {
        const { message } = err.response?.data || {};
        console.error("Couldn't create holiday order", err, err.response?.data);
        reportException(err, httpErrorContext("create_holiday_order", err));
        if (isPaidPostBack(order)) {
          throw err; // Card retries it; the customer has already paid
        }
        if (throwErrors) throw new Error(message || String(err));
        window.alert(`Couldn't create holiday order: ${message || err}`);
      });
  };

  const menu = data?.menu || null;
  const bundles = data?.bundles || [];
  const user = data?.user || null;
  const order = data?.order || null;
  const holidayMenu = data?.holidayMenu || null;
  const holidayOrder = data?.holidayOrder || null;
  const { enablePayWhatYouCan, payWhatYouCanHtml } = menu || {};
  // waits for the pizza menu too, so its tab doesn't appear late
  const loading = !data || pizza === undefined;
  const showTabs = !error && !loading && (!!holidayMenu || !!pizza);

  return (
    <SettingsContext.Provider
      value={{
        enablePayWhatYouCan,
        payWhatYouCanHtml,
        bundles,
        onRefresh: refresh,
        showCredits: !_.isNil(user), // could push this setting into marketplace vs menu?
      }}
    >
      <DayContext.Provider
        value={{
          ignoreDeadline,
        }}
      >
        {showTabs ? (
          <MenuTabs
            handleCreateRegularOrder={handleCreateOrder}
            handleCreateHolidayOrder={handleCreateHolidayOrder}
            isEditingOrder={isEditingOrder}
            regularMenu={menu}
            regularOrder={order}
            holidayMenu={holidayMenu}
            holidayOrder={holidayOrder}
            setIsEditingOrder={setIsEditingOrder}
            user={user}
            initialTab={tab}
            pizza={
              pizza
                ? {
                    data: pizza,
                    panel: (
                      <PizzaTab data={pizza} uid={uid} onData={setPizza} />
                    ),
                  }
                : null
            }
          />
        ) : (
          <Layout
            error={error}
            handleCreateOrder={handleCreateOrder}
            isEditingOrder={isEditingOrder}
            menu={loading ? null : menu}
            order={order}
            setIsEditingOrder={setIsEditingOrder}
            user={user}
            initialTab={tab}
          />
        )}
      </DayContext.Provider>
    </SettingsContext.Provider>
  );
}
