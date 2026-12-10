// Search-as-you-type member picker for admin forms (credit items, orders).
// Replaces a <select> of every user: type part of a name or email, pick from
// the top matches, each shown with its credit balance and recent orders.
// It owns a hidden input with the form field's name, so the form posts
// user_id exactly as the select did.
import React from "react";
import axios from "axios";
import { DateTime } from "luxon";
import type { AdminUserSearchResult } from "../../types/api";

export const SEARCH_URL = "/admin/users/search.json";
const DEBOUNCE_MS = 200;

type Props = {
  /** The form field name, e.g. "credit_item[user_id]" */
  name: string;
  /** id for the search input, so the form's <label for> still points at it */
  inputId?: string;
  /** Preselected member (from ?credit_item[user_id]= or a failed save) */
  initialUserId?: number | null;
  debounceMs?: number;
  /**
   * Search-box mode (the member search on the users index and dashboard):
   * picking a member calls this instead of filling a field. The box itself
   * carries `name`, so Enter with no match, or the form's Search button,
   * still runs the full search.
   */
  onChoose?: (user: AdminUserSearchResult) => void;
  initialQuery?: string;
  placeholder?: string;
  /** focus on load, only where there's a mouse (no keyboard pop-up on phones) */
  autoFocus?: boolean;
};

function lastOrderDate(iso: string): string {
  const dt = DateTime.fromISO(iso, { locale: "en-US" });
  return dt.year === DateTime.now().year
    ? dt.toFormat("LLL d")
    : dt.toFormat("LLL d, yyyy");
}

export function orderSummary(user: AdminUserSearchResult): string {
  const parts: string[] = [];
  if (user.lastOrderAt) {
    const menu = user.lastMenuName ? ` (${user.lastMenuName})` : "";
    parts.push(`Last order ${lastOrderDate(user.lastOrderAt)}${menu}`);
  } else {
    parts.push("No orders yet");
  }
  parts.push(
    `${user.recentOrders} ${user.recentOrders === 1 ? "order" : "orders"} in 3 mo`
  );
  return parts.join(" · ");
}

function UserDetails({ user }: { user: AdminUserSearchResult }) {
  return (
    <>
      <span className="user-picker__top">
        <span className="user-picker__name">{user.name}</span>
        <span
          className={
            "user-picker__credits" +
            (user.creditBalance < 0 ? " user-picker__credits--negative" : "")
          }
        >
          {user.creditBalance} cr
        </span>
      </span>
      <span className="user-picker__email">
        {user.email}
        {user.additionalEmail ? `, ${user.additionalEmail}` : ""}
      </span>
      <span className="user-picker__context">
        {orderSummary(user)}
        {user.receiveWeeklyMenu ? " · gets weekly menu" : ""}
      </span>
    </>
  );
}

export default function UserPicker({
  name,
  inputId,
  initialUserId,
  debounceMs = DEBOUNCE_MS,
  onChoose,
  initialQuery = "",
  placeholder = "Search by name or email",
  autoFocus = false,
}: Props) {
  const [selected, setSelected] = React.useState<AdminUserSearchResult | null>(
    null
  );
  const [query, setQuery] = React.useState(initialQuery);
  const [results, setResults] = React.useState<AdminUserSearchResult[]>([]);
  const [open, setOpen] = React.useState(false);
  const [active, setActive] = React.useState(0);
  const [loading, setLoading] = React.useState(false);
  const [error, setError] = React.useState(false);
  const requestSeq = React.useRef(0);
  const inputRef = React.useRef<HTMLInputElement>(null);
  const listId = `${inputId || "user-picker"}-results`;
  const navigate = Boolean(onChoose);

  React.useEffect(() => {
    if (!autoFocus || !window.matchMedia?.("(pointer: fine)").matches) return;
    const input = inputRef.current;
    if (!input) return;
    input.focus();
    // put the cursor after a search that's already there
    const end = input.value.length;
    try {
      input.setSelectionRange(end, end);
    } catch {
      // type=search doesn't take a selection in every browser
    }
  }, [autoFocus]);

  // Prefill: look up the preselected member so the summary shows.
  React.useEffect(() => {
    if (!initialUserId) return;
    axios
      .get<AdminUserSearchResult[]>(SEARCH_URL, {
        params: { ids: initialUserId },
      })
      .then(({ data }) => {
        if (data[0]) setSelected(data[0]);
      })
      .catch((err) => console.error("couldn't load member", err));
  }, [initialUserId]);

  // Debounced search. A newer request wins: older responses are dropped.
  // (An empty query shows no list, so there's nothing to clear here.)
  React.useEffect(() => {
    const q = query.trim();
    if (!q) {
      requestSeq.current += 1;
      return;
    }
    const timer = setTimeout(() => {
      const seq = ++requestSeq.current;
      axios
        .get<AdminUserSearchResult[]>(SEARCH_URL, { params: { q } })
        .then(({ data }) => {
          if (seq !== requestSeq.current) return;
          setResults(data);
          setActive(0);
          setError(false);
          setLoading(false);
        })
        .catch((err) => {
          if (seq !== requestSeq.current) return;
          console.error("user search failed", err);
          setError(true);
          setLoading(false);
        });
    }, debounceMs);
    return () => clearTimeout(timer);
  }, [query, debounceMs]);

  const showList = open && query.trim().length > 0;

  const choose = (user: AdminUserSearchResult) => {
    if (onChoose) {
      setOpen(false);
      onChoose(user);
      return;
    }
    setSelected(user);
    setOpen(false);
    setQuery("");
    setResults([]);
  };

  // the member picked before Change, so Escape can put them back
  const previous = React.useRef<AdminUserSearchResult | null>(null);

  const change = () => {
    previous.current = selected;
    setSelected(null);
    setOpen(true);
    // focus after the search box renders
    setTimeout(() => inputRef.current?.focus(), 0);
  };

  const onKeyDown = (event: React.KeyboardEvent<HTMLInputElement>) => {
    switch (event.key) {
      case "ArrowDown":
        event.preventDefault();
        setOpen(true);
        setActive((i) => Math.min(i + 1, Math.max(results.length - 1, 0)));
        break;
      case "ArrowUp":
        event.preventDefault();
        setActive((i) => Math.max(i - 1, 0));
        break;
      case "Enter":
        if (showList && results[active]) {
          event.preventDefault();
          choose(results[active]);
        } else if (!navigate) {
          // a picker never submits its form from the search box
          event.preventDefault();
        }
        // search-box mode with nothing to pick: the form runs the search
        break;
      case "Escape":
        // close the list, then clear the box, then undo Change
        event.preventDefault();
        if (showList) {
          setOpen(false);
        } else if (query) {
          setQuery("");
        } else if (previous.current) {
          choose(previous.current);
        }
        break;
    }
  };

  return (
    <div className="user-picker">
      {!navigate && (
        <input type="hidden" name={name} value={selected?.id ?? ""} />
      )}
      {selected ? (
        <div
          className="user-picker__selected"
          data-testid="user-picker-selected"
        >
          <div className="user-picker__details">
            <UserDetails user={selected} />
          </div>
          <button
            type="button"
            className="user-picker__change"
            onClick={change}
          >
            Change
          </button>
        </div>
      ) : (
        <div className="user-picker__search">
          <input
            ref={inputRef}
            id={inputId}
            name={navigate ? name : undefined}
            type="search"
            className="user-picker__input"
            placeholder={placeholder}
            enterKeyHint="search"
            autoCapitalize="off"
            autoCorrect="off"
            spellCheck={false}
            autoComplete="off"
            role="combobox"
            aria-autocomplete="list"
            aria-expanded={showList}
            aria-controls={listId}
            aria-activedescendant={
              showList && results[active] ? `${listId}-${active}` : undefined
            }
            value={query}
            onChange={(e) => {
              setQuery(e.target.value);
              setLoading(e.target.value.trim().length > 0);
              setOpen(true);
            }}
            onFocus={() => {
              // a search carried over from the last page doesn't pop the list
              if (!navigate || query !== initialQuery) setOpen(true);
            }}
            onBlur={() => setOpen(false)}
            onKeyDown={onKeyDown}
          />
          {showList && (
            <ul className="user-picker__results" id={listId} role="listbox">
              {results.map((user, i) => (
                <li
                  key={user.id}
                  id={`${listId}-${i}`}
                  role="option"
                  aria-selected={i === active}
                  className={
                    "user-picker__option" +
                    (i === active ? " user-picker__option--active" : "")
                  }
                  // mousedown, not click: it fires before the input's blur
                  // closes the list
                  onMouseDown={(e) => {
                    e.preventDefault();
                    choose(user);
                  }}
                  onMouseEnter={() => setActive(i)}
                >
                  <UserDetails user={user} />
                </li>
              ))}
              {results.length === 0 && (
                <li className="user-picker__empty">
                  {error
                    ? "Search failed. Try again?"
                    : loading
                      ? "Searching…"
                      : "No members match."}
                </li>
              )}
            </ul>
          )}
        </div>
      )}
    </div>
  );
}
