import React, { useEffect, useRef, useState } from "react";
import styled, { css, keyframes } from "styled-components";
import { formatMoney } from "accounting";

import { readdPayload, useApi } from "../Context";
import type { AdminMenuItem, AdminPickupDay } from "../../../types/api";
import { dayLabels } from "../lib/shopTime";
import { itemDayFor, priceAndCredits } from "../lib/summary";
import { phone, theme } from "../theme";
import { Thumb } from "./AddBar";
import NumberField from "./NumberField";
import {
  Button,
  Card,
  Confirm,
  Hint,
  SectionLabel,
  Stamp,
  TextLink,
  Toggle,
  focusRing,
} from "./ui";

type ItemRowProps = {
  item: AdminMenuItem;
  pickupDays: AdminPickupDay[];
  open: boolean;
  onToggle: () => void;
  highlighted: boolean;
  /** null when the list is filtered: the order can't change then */
  onMove: ((delta: -1 | 1) => void) | null;
  isFirst: boolean;
  isLast: boolean;
};

// One compact line per item: photo, name, price, and the settings that change
// week to week (who can order, which days, each day's limit) edited right in
// the row. The rare ones (pricing, per-day vs per-week, remove) sit under More.
export default function ItemRow({
  item,
  pickupDays,
  open,
  onToggle,
  highlighted,
  onMove,
  isFirst,
  isLast,
}: ItemRowProps) {
  const rowRef = useRef<HTMLElement | null>(null);

  // just added: bring it into view (the Wheat fade is CSS)
  useEffect(() => {
    if (highlighted) {
      rowRef.current?.scrollIntoView?.({
        block: "nearest",
        behavior: "smooth",
      });
    }
  }, [highlighted]);

  const reorderHint = onMove ? undefined : "Show all items to change the order";

  return (
    <RowCard
      as="article"
      ref={rowRef}
      data-testid={`menu-item-card-${item.itemId}`}
      $highlighted={highlighted}
    >
      <Line>
        <Main type="button" aria-expanded={open} onClick={onToggle}>
          <Thumb item={item} size={32} />
          <MainText>
            <Name>{item.name}</Name>
            <Price>{priceAndCredits(item, formatMoney)}</Price>
          </MainText>
        </Main>
        <InlineControls item={item} pickupDays={pickupDays} />
        <Side>
          <StampSlot>
            {item.orderedCount > 0 && (
              <Stamp>{item.orderedCount} ordered</Stamp>
            )}
          </StampSlot>
          <Button
            variant="quiet"
            aria-label={`Move ${item.name} up`}
            title={reorderHint ?? "Move up"}
            disabled={!onMove || isFirst}
            onClick={() => onMove?.(-1)}
          >
            ↑
          </Button>
          <Button
            variant="quiet"
            aria-label={`Move ${item.name} down`}
            title={reorderHint ?? "Move down"}
            disabled={!onMove || isLast}
            onClick={() => onMove?.(1)}
          >
            ↓
          </Button>
          <Button
            variant="quiet"
            aria-expanded={open}
            aria-label={open ? `Close ${item.name}` : `More for ${item.name}`}
            onClick={onToggle}
          >
            {open ? "Close" : "More"}
          </Button>
        </Side>
      </Line>
      {open && <Editor item={item} />}
    </RowCard>
  );
}

// Who can order, and each pickup day with its limit beside it: the edits made
// most weeks, one click each, no panel to open.
function InlineControls({
  item,
  pickupDays,
}: {
  item: AdminMenuItem;
  pickupDays: AdminPickupDay[];
}) {
  const api = useApi();
  const { menuItemId } = item;
  const labels = dayLabels(pickupDays);

  function handleDay(pickupDayId: number, isAdd: boolean) {
    console.log("menuItemId", menuItemId, "pickupDayId", pickupDayId, "isAdd", isAdd); // prettier-ignore
    const action = isAdd
      ? api.menuItemPickupDay.add
      : api.menuItemPickupDay.remove;
    action({ menuItemId, pickupDayId });
  }

  return (
    <Controls>
      <Cluster role="group" aria-label={`Who can order ${item.name}`}>
        <Toggle
          small
          ariaLabel="Subscribers"
          title="Subscribers can order it"
          checked={item.subscriber}
          onChange={(subscriber) =>
            api.menuItem.update(menuItemId, { subscriber })
          }
        >
          Subs
        </Toggle>
        <Toggle
          small
          ariaLabel="Marketplace"
          title="Marketplace customers can order it"
          checked={item.marketplace}
          onChange={(marketplace) =>
            api.menuItem.update(menuItemId, { marketplace })
          }
        >
          Mkt
        </Toggle>
        {!item.subscriber && !item.marketplace && (
          <Hidden>Hidden from everyone</Hidden>
        )}
      </Cluster>
      <Cluster role="group" aria-label={`Pickup days for ${item.name}`}>
        {pickupDays.map((pickupDay) => {
          const itemDay = itemDayFor(item, pickupDay);
          const label = labels.get(pickupDay.id) || "";
          return (
            <DayPair key={pickupDay.id}>
              <Toggle
                small
                checked={Boolean(itemDay)}
                onChange={(on) => handleDay(pickupDay.id, on)}
              >
                {label}
              </Toggle>
              {itemDay && item.limitType === "day" && (
                <NumberField
                  compact
                  label={`${label} limit`}
                  placeholder="∞"
                  value={itemDay.limit}
                  // id 0: just switched on, its row isn't back from the server
                  disabled={itemDay.id === 0}
                  onSave={(limit) =>
                    api.menuItemPickupDay.updateLimit({ id: itemDay.id, limit })
                  }
                />
              )}
              {!(itemDay && item.limitType === "day") && (
                <LimitSpacer aria-hidden="true" />
              )}
            </DayPair>
          );
        })}
        {item.limitType === "week" && (
          <DayPair>
            <WeekWord>week</WeekWord>
            <NumberField
              compact
              label="limit per week"
              placeholder="∞"
              value={item.weeklyLimit}
              onSave={(weeklyLimit) =>
                api.menuItem.update(menuItemId, { weeklyLimit })
              }
            />
          </DayPair>
        )}
      </Cluster>
    </Controls>
  );
}

function Editor({ item }: { item: AdminMenuItem }) {
  const api = useApi();
  const [confirmingRemove, setConfirmingRemove] = useState(false);
  const { menuItemId, name } = item;
  const amount = formatMoney(item.price);

  function remove() {
    // everything needed to put it back, read before it goes
    const putBack = readdPayload(item);
    api.menuItem.remove(item.itemId);
    api.notify({
      kind: "ok",
      text: `Removed ${name}.`,
      undo: () => {
        api.menuItem
          .add(putBack)
          .then(() => api.notify({ kind: "ok", text: `Put ${name} back.` }))
          .catch((error) =>
            api.notify({
              kind: "error",
              text:
                error?.response?.data?.error || `We couldn't put ${name} back.`,
            })
          );
      },
    });
  }

  return (
    <EditorBox>
      <Group>
        <SectionLabel>Pricing</SectionLabel>
        <Chips>
          <Toggle
            checked={item.payWhatYouCan}
            title="Off makes the price a fixed minimum at checkout"
            onChange={(payWhatYouCan) =>
              api.menuItem.update(menuItemId, { payWhatYouCan })
            }
          >
            Pay what you can
          </Toggle>
        </Chips>
        <Hint>
          {item.payWhatYouCan
            ? `${amount} is the suggested price. Customers can pay less or more for this item.`
            : `${amount} is the minimum at checkout. Use when the money is owed to a vendor or the price has to hold.`}
        </Hint>
      </Group>

      <Group>
        <SectionLabel>Limits</SectionLabel>
        {/* Per day: each pickup day has its own limit. Per week: one limit
            shared by every pickup day (the per-day limits are kept, and come
            back on switching). */}
        <Chips role="radiogroup" aria-label="Limit">
          <LimitWord>Limit</LimitWord>
          {(["day", "week"] as const).map((type) => (
            <Toggle
              key={type}
              type="radio"
              name={`limit-type-${menuItemId}`}
              showState={false}
              checked={item.limitType === type}
              onChange={() =>
                api.menuItem.update(menuItemId, { limitType: type })
              }
            >
              {type === "day" ? "Per day" : "Per week"}
            </Toggle>
          ))}
        </Chips>
        <Hint>
          The boxes beside each day are its limit; per week shows one box for
          the whole week. Blank (∞) is no limit. 0 means sold out.
        </Hint>
      </Group>

      <Footer>
        {confirmingRemove ? (
          <Confirm role="group" aria-label={`Remove ${name}?`}>
            <span>{item.orderedCount} already ordered. Remove anyway?</span>
            <Button variant="danger" onClick={remove}>
              Remove
            </Button>
            <Button onClick={() => setConfirmingRemove(false)}>Keep</Button>
          </Confirm>
        ) : (
          <Button
            variant="danger"
            title="remove from menu"
            onClick={() =>
              item.orderedCount > 0 ? setConfirmingRemove(true) : remove()
            }
          >
            Remove from menu
          </Button>
        )}
        <TextLink
          href={`/admin/items/${item.itemId}/edit`}
          target="_blank"
          rel="noreferrer"
        >
          Edit item details
        </TextLink>
      </Footer>
    </EditorBox>
  );
}

const fade = keyframes`
  from { background-color: ${"#F7E4C6"}; }
  to { background-color: #fff; }
`;

const RowCard = styled(Card)<{ $highlighted: boolean }>`
  ${({ $highlighted }) =>
    $highlighted &&
    css`
      animation: ${fade} 2.4s ease-out;
      @media (prefers-reduced-motion: reduce) {
        animation: none;
        border-color: ${theme.purple};
      }
    `}
`;

const Line = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 12px;
  padding: 4px 6px;
`;

const Main = styled.button`
  && {
    display: flex;
    flex: 1 1 150px;
    align-items: center;
    gap: 8px;
    min-width: 0;
    min-height: 36px;
    margin: 0;
    padding: 2px;
    border: 0;
    border-radius: ${theme.radius};
    background: none;
    box-shadow: none;
    text-shadow: none;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 14px;
    font-weight: 400;
    letter-spacing: 0;
    text-align: left;
    text-transform: none;
    cursor: pointer;
  }
  &&:focus-visible {
    ${focusRing}
  }
`;

const MainText = styled.span`
  display: flex;
  flex-direction: column;
  min-width: 0;
`;

const Name = styled.span`
  font-size: 14px;
  font-weight: 700;
  line-height: 1.25;
`;

const Price = styled.span`
  color: ${theme.ink};
  font-family: ${theme.accent};
  font-size: 12px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  white-space: nowrap;
`;

const Side = styled.div`
  display: flex;
  align-items: center;
  gap: 2px;
  margin-left: auto;
`;

const Controls = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px 14px;
  ${phone} {
    order: 3;
    flex-basis: 100%;
  }
`;

const Cluster = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 6px;
  & > label {
    min-width: 54px;
  }
`;

const DayPair = styled.span`
  display: inline-flex;
  align-items: center;
  gap: 3px;
  & > label {
    min-width: 54px;
  }
`;

// holds the limit box's place on a day that's off, so columns line up
const LimitSpacer = styled.span`
  display: inline-block;
  width: 40px;
  ${phone} {
    display: none;
  }
`;

const StampSlot = styled.span`
  display: inline-flex;
  justify-content: flex-end;
  min-width: 92px;
  ${phone} {
    min-width: 0;
  }
`;

const Hidden = styled.span`
  color: ${theme.red};
  font-size: 13px;
  font-weight: 600;
`;

const WeekWord = styled.span`
  color: ${theme.inkSoft};
  font-size: 13px;
  font-weight: 600;
`;

const EditorBox = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px 24px;
  padding: 10px 12px;
  border-top: 1px solid ${theme.line};
  ${phone} {
    grid-template-columns: minmax(0, 1fr);
  }
`;

const Group = styled.div`
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-width: 0;
`;

const Chips = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
`;

const LimitWord = styled.span`
  color: ${theme.ink};
  font-size: 15px;
  font-weight: 600;
`;

const Footer = styled.div`
  grid-column: 1 / -1;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 10px 16px;
  padding-top: 12px;
  border-top: 1px solid ${theme.line};
`;
