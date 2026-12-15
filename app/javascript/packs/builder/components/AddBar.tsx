import React, { useEffect, useId, useRef, useState } from "react";
import styled from "styled-components";
import { formatMoney } from "../../../lib/money";

import { useApi } from "../Context";
import type { AdminItem, AdminPickupDay } from "../../../types/api";
import { dayLabels } from "../lib/shopTime";
import { priceAndCredits } from "../lib/summary";
import { phone, theme, touch } from "../theme";
import CreateItemForm from "./CreateItemForm";
import { Button, Card, Hint, Input, SectionLabel, Toggle } from "./ui";

type AddBarProps = {
  items: AdminItem[];
  /** Item ids already on the menu */
  onMenu: number[];
  pickupDays: AdminPickupDay[];
};

/** How the next items are added; sticky while the page is open. */
export type AddOptions = {
  subscriber: boolean;
  marketplace: boolean;
  payWhatYouCan: boolean;
  /** Days to leave out. Kept as exclusions so a day added later is included. */
  skipDayIds: number[];
};

const DEFAULTS: AddOptions = {
  subscriber: true,
  marketplace: true,
  payWhatYouCan: true,
  skipDayIds: [],
};

function errorMessage(error: unknown, fallback: string): string {
  const data = (error as { response?: { data?: { error?: string } } })?.response
    ?.data;
  return data?.error || fallback;
}

/** Name matches first, then description matches; each group A to Z. */
export function searchItems(items: AdminItem[], query: string): AdminItem[] {
  const named = items.filter((item) => item.name.trim().length > 0);
  const byName = (a: AdminItem, b: AdminItem) =>
    a.name.localeCompare(b.name, "en", { sensitivity: "base" });
  const q = query.trim().toLowerCase();
  if (q === "") return [...named].sort(byName);

  const inName = named.filter((item) => item.name.toLowerCase().includes(q));
  const inDescription = named.filter(
    (item) =>
      !item.name.toLowerCase().includes(q) &&
      (item.description || "").toLowerCase().includes(q)
  );
  return [...inName.sort(byName), ...inDescription.sort(byName)];
}

/** The price most items have: what a new item probably costs. */
function usualPrice(items: AdminItem[]): string {
  const counts = new Map<number, number>();
  items.forEach((item) => {
    if (item.price > 0)
      counts.set(item.price, (counts.get(item.price) || 0) + 1);
  });
  const [price] = [...counts.entries()].sort((a, b) => b[1] - a[1])[0] || [];
  return price === undefined ? "" : String(price);
}

export default function AddBar({ items, onMenu, pickupDays }: AddBarProps) {
  const api = useApi();
  const id = useId();
  const inputRef = useRef<HTMLInputElement | null>(null);
  const listRef = useRef<HTMLUListElement | null>(null);
  const [query, setQuery] = useState("");
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);
  const [options, setOptions] = useState<AddOptions>(DEFAULTS);
  const [showOptions, setShowOptions] = useState(false);
  // Items whose add is on its way to the server: already out of the results
  const [adding, setAdding] = useState<number[]>([]);
  const [creating, setCreating] = useState<string | null>(null);

  const taken = new Set([...onMenu, ...adding]);
  const results = searchItems(
    items.filter((item) => !taken.has(item.id)),
    query
  );
  // The last row is always "create a new item"
  const createIndex = results.length;
  const typed = query.trim();
  const labels = dayLabels(pickupDays);

  useEffect(() => {
    const row = listRef.current?.querySelector('[aria-selected="true"]');
    if (row instanceof HTMLElement) row.scrollIntoView?.({ block: "nearest" });
  }, [active, open]);

  // Read at click time from the days on screen now, so a pickup day added
  // after the page loaded is included.
  function addPayload() {
    return {
      subscriber: options.subscriber,
      marketplace: options.marketplace,
      payWhatYouCan: options.payWhatYouCan,
      pickupDayIds: pickupDays
        .map((day) => day.id)
        .filter((dayId) => !options.skipDayIds.includes(dayId)),
    };
  }

  function add(item: AdminItem) {
    setQuery("");
    setActive(0);
    setOpen(false);
    inputRef.current?.focus();
    setAdding((ids) => [...ids, item.id]);
    api.menuItem
      .add({ itemId: item.id, ...addPayload() })
      .then((menu) => {
        api.highlight(menu.addedMenuItemId ?? null);
        api.notify({
          kind: "ok",
          text: `Added ${item.name}.`,
          undo: () => {
            api.menuItem.remove(item.id);
            api.notify({ kind: "ok", text: `Took ${item.name} back off.` });
          },
        });
      })
      .catch((error) => {
        api.notify({
          kind: "error",
          text: errorMessage(error, `We couldn't add ${item.name}.`),
        });
      })
      .finally(() => setAdding((ids) => ids.filter((x) => x !== item.id)));
  }

  function startCreating() {
    setCreating(typed);
    setOpen(false);
  }

  function choose(index: number) {
    if (index === createIndex) {
      startCreating();
    } else if (results[index]) {
      add(results[index]);
    }
  }

  function handleKeyDown(event: React.KeyboardEvent<HTMLInputElement>) {
    if (event.key === "ArrowDown") {
      event.preventDefault();
      setActive(open ? Math.min(active + 1, createIndex) : 0);
      setOpen(true);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      setActive(Math.max(active - 1, 0));
    } else if (event.key === "Enter") {
      event.preventDefault();
      if (open) choose(active);
      else setOpen(true);
    } else if (event.key === "Escape") {
      setOpen(false);
    }
  }

  const optionId = (index: number) => `${id}-option-${index}`;
  const changed = describeOptions(options, pickupDays, labels);

  return (
    <Wrap data-whats-new="menu-builder-add">
      <BarRow>
        <SearchBox
          onBlur={(event) => {
            if (!event.currentTarget.contains(event.relatedTarget)) {
              setOpen(false);
            }
          }}
        >
          <Input
            ref={inputRef}
            type="text"
            role="combobox"
            aria-label="Add an item"
            aria-expanded={open}
            aria-controls={`${id}-results`}
            aria-autocomplete="list"
            aria-activedescendant={open ? optionId(active) : undefined}
            autoComplete="off"
            placeholder="Add an item: type a name…"
            value={query}
            onChange={(event) => {
              setQuery(event.target.value);
              setActive(0);
              setOpen(true);
            }}
            onFocus={() => setOpen(true)}
            onClick={() => setOpen(true)}
            onKeyDown={handleKeyDown}
          />
          {open && (
            <Results ref={listRef} id={`${id}-results`} role="listbox">
              {results.map((item, index) => (
                <Result
                  key={item.id}
                  id={optionId(index)}
                  role="option"
                  aria-selected={index === active}
                  $active={index === active}
                  // keep the input focused; the click does the adding
                  onMouseDown={(event) => event.preventDefault()}
                  onMouseEnter={() => setActive(index)}
                  onClick={() => choose(index)}
                >
                  <Thumb item={item} />
                  <ResultText>
                    <ResultName>{item.name}</ResultName>
                    <ResultMeta>
                      {priceAndCredits(item, formatMoney)}
                    </ResultMeta>
                  </ResultText>
                </Result>
              ))}
              <Result
                id={optionId(createIndex)}
                role="option"
                aria-selected={active === createIndex}
                $active={active === createIndex}
                onMouseDown={(event) => event.preventDefault()}
                onMouseEnter={() => setActive(createIndex)}
                onClick={() => choose(createIndex)}
              >
                <CreateText>
                  {typed
                    ? `+ Create “${typed}” as a new item`
                    : "+ Create a new item"}
                </CreateText>
              </Result>
            </Results>
          )}
        </SearchBox>
        <Button
          aria-expanded={showOptions}
          aria-controls={`${id}-options`}
          onClick={() => setShowOptions(!showOptions)}
        >
          Options
        </Button>
      </BarRow>
      {changed && !showOptions && <Hint>Adding to: {changed}</Hint>}
      {showOptions && (
        <OptionsCard
          id={`${id}-options`}
          role="group"
          aria-label="Options for items you add"
        >
          <SectionLabel>The next items you add go to</SectionLabel>
          <OptionRow>
            <Toggle
              checked={options.subscriber}
              onChange={(subscriber) => setOptions({ ...options, subscriber })}
            >
              Subscribers
            </Toggle>
            <Toggle
              checked={options.marketplace}
              onChange={(marketplace) =>
                setOptions({ ...options, marketplace })
              }
            >
              Marketplace
            </Toggle>
            <Toggle
              checked={options.payWhatYouCan}
              title="Off makes the price a fixed minimum at checkout"
              onChange={(payWhatYouCan) =>
                setOptions({ ...options, payWhatYouCan })
              }
            >
              Pay what you can
            </Toggle>
          </OptionRow>
          <OptionRow>
            {pickupDays.map((day) => (
              <Toggle
                key={day.id}
                checked={!options.skipDayIds.includes(day.id)}
                onChange={(on) =>
                  setOptions({
                    ...options,
                    skipDayIds: on
                      ? options.skipDayIds.filter((x) => x !== day.id)
                      : [...options.skipDayIds, day.id],
                  })
                }
              >
                {labels.get(day.id)}
              </Toggle>
            ))}
          </OptionRow>
        </OptionsCard>
      )}
      {creating !== null && (
        <CreateItemForm
          // a new name typed into the bar starts a fresh form
          key={creating}
          initialName={creating}
          initialPrice={usualPrice(items)}
          addOptions={addPayload}
          onCreated={() => {
            setCreating(null);
            setQuery("");
            inputRef.current?.focus();
          }}
          onCancel={() => {
            setCreating(null);
            inputRef.current?.focus();
          }}
        />
      )}
    </Wrap>
  );
}

function describeOptions(
  options: AddOptions,
  pickupDays: AdminPickupDay[],
  labels: Map<number, string>
): string | null {
  const parts: string[] = [];
  const days = pickupDays.filter((day) => !options.skipDayIds.includes(day.id));
  if (days.length !== pickupDays.length) {
    parts.push(
      days.length === 0
        ? "no pickup days"
        : `${days.map((day) => labels.get(day.id)).join(", ")} only`
    );
  }
  if (!options.subscriber && !options.marketplace) {
    parts.push("hidden from everyone");
  } else if (!options.subscriber) {
    parts.push("Marketplace only");
  } else if (!options.marketplace) {
    parts.push("Subscribers only");
  }
  if (!options.payWhatYouCan) parts.push("fixed price");
  return parts.length > 0 ? parts.join(" · ") : null;
}

export function Thumb({
  item,
  size = 40,
}: {
  item: { name: string; imagePath?: string | null; image?: string | null };
  size?: number;
}) {
  const src = item.imagePath ?? item.image;
  return src ? (
    <ThumbImage $size={size} src={src} alt="" loading="lazy" />
  ) : (
    <ThumbBlank $size={size} aria-hidden="true">
      {item.name.trim().charAt(0)}
    </ThumbBlank>
  );
}

const Wrap = styled.div`
  display: flex;
  flex-direction: column;
  gap: 8px;
`;

const BarRow = styled.div`
  display: flex;
  gap: 8px;
  align-items: flex-start;
`;

const SearchBox = styled.div`
  position: relative;
  flex: 1 1 auto;
  min-width: 0;
`;

const Results = styled.ul`
  && {
    position: absolute;
    z-index: 20;
    top: calc(100% + 4px);
    left: 0;
    right: 0;
    max-height: 340px;
    margin: 0;
    padding: 4px;
    overflow-y: auto;
    list-style: none;
    border: 1px solid ${theme.line};
    border-radius: ${theme.cardRadius};
    background: ${theme.white};
    box-shadow: 0 4px 12px rgba(46, 41, 39, 0.12);
  }
`;

const Result = styled.li<{ $active: boolean }>`
  && {
    display: flex;
    align-items: center;
    gap: 10px;
    min-height: 40px;
    margin: 0;
    padding: 4px 8px;
    border-radius: ${theme.radius};
    background: ${({ $active }) => ($active ? theme.wheat : "transparent")};
    color: ${theme.ink};
    list-style: none;
    cursor: pointer;
  }
  ${touch} {
    && {
      min-height: ${theme.tap};
    }
  }
  ${phone} {
    && {
      min-height: ${theme.tap};
    }
  }
`;

const ResultText = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 2px 10px;
  min-width: 0;
`;

const ResultName = styled.span`
  font-size: 15px;
  font-weight: 600;
`;

const ResultMeta = styled.span`
  color: ${theme.inkSoft};
  font-family: ${theme.accent};
  font-size: 13px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
`;

const CreateText = styled.span`
  color: ${theme.purple};
  font-size: 15px;
  font-weight: 700;
`;

const thumbSize = ({ $size }: { $size: number }) => `
  flex: 0 0 auto;
  width: ${$size}px;
  height: ${$size}px;
  border-radius: ${theme.radius};
`;

const ThumbImage = styled.img<{ $size: number }>`
  ${thumbSize}
  object-fit: cover;
  background: ${theme.wheat};
`;

const ThumbBlank = styled.span<{ $size: number }>`
  ${thumbSize}
  display: inline-flex;
  align-items: center;
  justify-content: center;
  background: ${theme.wheat};
  color: ${theme.crust};
  font-family: ${theme.accent};
  font-size: ${({ $size }) => Math.round($size * 0.42)}px;
  text-transform: uppercase;
`;

const OptionsCard = styled(Card)`
  padding: 12px;
  display: flex;
  flex-direction: column;
  gap: 8px;
`;

const OptionRow = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  ${phone} {
    gap: 6px;
  }
`;
