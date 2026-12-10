import React, { useId, useState } from "react";
import styled from "styled-components";

import { useApi } from "../Context";
import type { AdminMenuItem, AdminPickupDay } from "../../../types/api";
import { dayLabels } from "../lib/shopTime";
import { itemDayFor, reorderChanges } from "../lib/summary";
import { phone, theme } from "../theme";
import ItemRow from "./ItemRow";
import { Hint, Toggle } from "./ui";

type ItemListProps = {
  menuItems: AdminMenuItem[];
  pickupDays: AdminPickupDay[];
  highlightId: number | null;
};

// "all", "day:<pickup day id>", "subscriber" or "marketplace"
type Filter = string;

// One list, one line of filter chips. (There used to be two rows of tabs,
// each drawing its own grid of cards.)
export default function ItemList({
  menuItems,
  pickupDays,
  highlightId,
}: ItemListProps) {
  const api = useApi();
  const filterName = useId();
  const [filter, setFilter] = useState<Filter>("all");
  const [openIds, setOpenIds] = useState<number[]>([]);
  const labels = dayLabels(pickupDays);

  const filters: Array<{ value: Filter; label: string }> = [
    { value: "all", label: "All" },
    ...pickupDays.map((day) => ({
      value: `day:${day.id}`,
      label: labels.get(day.id) || "",
    })),
    { value: "subscriber", label: "Subscribers" },
    { value: "marketplace", label: "Marketplace" },
  ];
  // a filter for a pickup day that's gone shows everything
  const current = filters.some((f) => f.value === filter) ? filter : "all";

  const shown = menuItems.filter((item) => {
    if (current === "subscriber") return item.subscriber;
    if (current === "marketplace") return item.marketplace;
    if (current.startsWith("day:")) {
      const day = pickupDays.find((d) => `day:${d.id}` === current);
      return Boolean(day && itemDayFor(item, day));
    }
    return true;
  });
  const filtered = current !== "all";

  function toggle(menuItemId: number) {
    setOpenIds((ids) =>
      ids.includes(menuItemId)
        ? ids.filter((id) => id !== menuItemId)
        : [...ids, menuItemId]
    );
  }

  return (
    <>
      <FilterLine role="group" aria-label="Show">
        {filters.map((f) => (
          <Toggle
            key={f.value}
            type="radio"
            name={filterName}
            showState={false}
            checked={current === f.value}
            onChange={() => setFilter(f.value)}
          >
            {f.label}
          </Toggle>
        ))}
        {filtered && (
          <Hint>
            {shown.length} of {menuItems.length} items
          </Hint>
        )}
      </FilterLine>
      {shown.length === 0 ? (
        <Empty>
          <em>no items</em>
        </Empty>
      ) : (
        <Rows>
          {shown.map((item) => {
            const index = menuItems.indexOf(item);
            return (
              <ItemRow
                key={item.menuItemId}
                item={item}
                pickupDays={pickupDays}
                open={openIds.includes(item.menuItemId)}
                onToggle={() => toggle(item.menuItemId)}
                highlighted={highlightId === item.menuItemId}
                isFirst={index === 0}
                isLast={index === menuItems.length - 1}
                onMove={
                  filtered
                    ? null
                    : (delta) =>
                        api.menuItem.reorder(
                          reorderChanges(menuItems, index, delta)
                        )
                }
              />
            );
          })}
        </Rows>
      )}
    </>
  );
}

const FilterLine = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  /* on a phone: one line that scrolls sideways, not two rows of chips */
  ${phone} {
    flex-wrap: nowrap;
    margin: 0 -12px;
    padding: 2px 12px;
    overflow-x: auto;
    scrollbar-width: none;
    &::-webkit-scrollbar {
      display: none;
    }
    & > * {
      flex: 0 0 auto;
    }
  }
`;

const Rows = styled.div`
  display: flex;
  flex-direction: column;
  gap: 6px;
`;

const Empty = styled.p`
  && {
    margin: 0;
    color: ${theme.inkSoft};
    font-size: 15px;
  }
`;
