import React, { useState, useEffect } from "react";
import axios from "axios";
import queryString from "query-string";
import _ from "lodash";
import { reportException } from "../../lib/errorReporter";
import { httpErrorContext } from "../../lib/httpErrorContext";
import { isPending, isRequiresAction } from "../buy/Card";

import { DayContext, SettingsContext } from "./Contexts";
import Layout from "./Layout";
import MenuTabs from "./MenuTabs";
import PizzaTab from "./PizzaTab";
import type {
  MenuOrderRequest,
  MenuResponse,
  MarketplaceOrderRequest,
  PreorderResponse,
  SaveOrderOptions,
} from "../../types/api";

// Network blips (no response at all) get retried before we report an error
// and give up — members on flaky mobile connections see them regularly.
// An object so tests can zero the delays (like resumeRetry in buy/Card).
export const menuFetchRetry = { delaysMs: [500, 1500] };

// The post-back after 3D Secure: the card has been charged, so a failure is
// retried by Card instead of being shown as "couldn't create order".
const isPaidPostBack = (order: MenuOrderRequest | MarketplaceOrderRequest) =>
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
  const {
    uid,
    ignoredeadline: ignoreDeadline,
    tab,
  } = queryString.parse(location.search) as {
    uid?: string;
    ignoredeadline?: string;
    tab?: string;
  };

  const fetchMenu = () => {
    const params = { uid };
    const id = _.get(location.pathname.match(/menus\/(.*)/), 1);
    const menuPath = id ? `/menus/${id}.json` : "/menu.json";

    const attempt = (tryIndex: number) => {
      axios
        .get<MenuResponse>(menuPath, { params })
        .then(({ data: newData }) => {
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

  // The Pizza tab (#489). A failure leaves the tab out rather than the menu;
  // a failed refresh keeps the tab as it was.
  const fetchPizza = () => {
    if (!pizzaMenuId) return;
    axios
      .get<PreorderResponse>("/pizza.json", {
        params: { menu_id: pizzaMenuId, uid },
      })
      .then(({ data: newData }) => setPizza(newData.menu ? newData : null))
      .catch((err) => {
        console.error("cant load pizza menu", err);
        reportException(err, httpErrorContext("pizza_fetch", err));
        setPizza((prev) => (prev === undefined ? null : prev));
      });
  };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(fetchPizza, []);

  // After buying credits or a pizza order: the balance shows in the header
  // (from the menu) and in the Pizza tab (its member), so reload both.
  const refresh = () => {
    fetchMenu();
    fetchPizza();
  };

  const handleCreateOrder = (
    order: MenuOrderRequest | MarketplaceOrderRequest,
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
    order: MenuOrderRequest | MarketplaceOrderRequest,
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
