import React from "react";
import axios from "axios";
import { reportException } from "../../lib/errorReporter";
import type { AdminCreditItemRequest } from "../../types/api";

export default function App() {
  const memoRef = React.createRef<HTMLInputElement>();
  const quantityRef = React.createRef<HTMLInputElement>();
  const userId = parseInt(
    window.location?.pathname.match(/users\/(.*)/)?.[1] ?? "",
    10
  );

  const handleSubmit = (event: React.FormEvent) => {
    event.preventDefault();
    const credit: AdminCreditItemRequest = {
      memo: memoRef.current?.value || "",
      quantity: Number(quantityRef.current?.value || 0),
      userId,
    };
    console.info(credit);
    axios
      .post(`/admin/credit_items.json`, credit)
      .then(() => {
        // reload page in browser, skip in test env (jsdom navigation is unimplemented)
        if (process.env.NODE_ENV !== "test") {
          window.location.reload();
        }
      })
      .catch((error) => {
        console.error("couldn't create credit", error);
        reportException(error, { kind: "admin_credit" });
        alert("Couldn't create credit?!");
      });
  };

  return (
    // Open: the user page puts this form in its own "Add credits" panel
    <details open>
      <summary>Add credit</summary>
      <form onSubmit={handleSubmit}>
        <fieldset>
          <ol>
            <li className="string input optional stringish">
              <label htmlFor="credit_entry_memo" className="label">
                Memo
              </label>
              <input id="credit_entry_memo" type="text" ref={memoRef} />
            </li>

            <li className="number input optional numeric stringish">
              <label htmlFor="credit_entry_quantity" className="label">
                Quantity
              </label>
              <input
                id="credit_entry_quantity"
                step="any"
                type="number"
                ref={quantityRef}
              />
            </li>
          </ol>
        </fieldset>
        <fieldset>
          <ol>
            <li
              className="action input_action "
              id="credit_entry_submit_action"
            >
              <input type="submit" value="Add credit" />
            </li>
          </ol>
        </fieldset>
      </form>
    </details>
  );
}
