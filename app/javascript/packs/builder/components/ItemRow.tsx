import React, { useEffect, useRef, useState } from "react";
import styled, { css, keyframes } from "styled-components";
import { formatMoney } from "accounting";

import { readdPayload, useApi } from "../Context";
import type { AdminMenuItem, AdminPickupDay } from "../../../types/api";
import { dayLabels } from "../lib/shopTime";
import { itemDayFor, itemSummary, priceAndCredits } from "../lib/summary";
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

// One line per item: photo, name, price, and what's set, with the controls a
// click away. The old cards showed a dozen controls for every item at once.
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
          <Thumb item={item} />
          <MainText>
            <NameLine>
              <Name>{item.name}</Name>
              <Price>{priceAndCredits(item, formatMoney)}</Price>
            </NameLine>
            <Summary>{itemSummary(item, pickupDays)}</Summary>
          </MainText>
        </Main>
        <Side>
          {item.orderedCount > 0 && <Stamp>{item.orderedCount} ordered</Stamp>}
          <Button
            variant="quiet"
            aria-label={`Move ${item.name} up`}
            title={reorderHint}
            disabled={!onMove || isFirst}
            onClick={() => onMove?.(-1)}
          >
            Up
          </Button>
          <Button
            variant="quiet"
            aria-label={`Move ${item.name} down`}
            title={reorderHint}
            disabled={!onMove || isLast}
            onClick={() => onMove?.(1)}
          >
            Down
          </Button>
          <Button aria-expanded={open} onClick={onToggle}>
            {open ? "Close" : "Edit"}
          </Button>
        </Side>
      </Line>
      {open && <Editor item={item} pickupDays={pickupDays} />}
    </RowCard>
  );
}

function Editor({
  item,
  pickupDays,
}: {
  item: AdminMenuItem;
  pickupDays: AdminPickupDay[];
}) {
  const api = useApi();
  const [confirmingRemove, setConfirmingRemove] = useState(false);
  const { menuItemId, name } = item;
  const labels = dayLabels(pickupDays);
  const amount = formatMoney(item.price);

  function handleDay(pickupDayId: number, isAdd: boolean) {
    console.log("menuItemId", menuItemId, "pickupDayId", pickupDayId, "isAdd", isAdd); // prettier-ignore
    const action = isAdd
      ? api.menuItemPickupDay.add
      : api.menuItemPickupDay.remove;
    action({ menuItemId, pickupDayId });
  }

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
        <SectionLabel>Who can order</SectionLabel>
        <Chips>
          <Toggle
            checked={item.subscriber}
            onChange={(subscriber) =>
              api.menuItem.update(menuItemId, { subscriber })
            }
          >
            Subscribers
          </Toggle>
          <Toggle
            checked={item.marketplace}
            onChange={(marketplace) =>
              api.menuItem.update(menuItemId, { marketplace })
            }
          >
            Marketplace
          </Toggle>
        </Chips>
      </Group>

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
        <SectionLabel>Pickup days and limits</SectionLabel>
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
        <Days>
          {pickupDays.map((pickupDay) => {
            const itemDay = itemDayFor(item, pickupDay);
            const label = labels.get(pickupDay.id) || "";
            return (
              <DayLine key={pickupDay.id}>
                <Toggle
                  checked={Boolean(itemDay)}
                  onChange={(on) => handleDay(pickupDay.id, on)}
                >
                  {label}
                </Toggle>
                {itemDay && item.limitType === "day" && (
                  <NumberField
                    label={`${label} limit`}
                    value={itemDay.limit}
                    // id 0: just switched on, its row isn't back from the server
                    disabled={itemDay.id === 0}
                    onSave={(limit) =>
                      api.menuItemPickupDay.updateLimit({
                        id: itemDay.id,
                        limit,
                      })
                    }
                  />
                )}
              </DayLine>
            );
          })}
        </Days>
        {item.limitType === "week" && (
          <DayLine>
            <WeekLabel>For the whole week</WeekLabel>
            <NumberField
              label="limit per week"
              value={item.weeklyLimit}
              onSave={(weeklyLimit) =>
                api.menuItem.update(menuItemId, { weeklyLimit })
              }
            />
          </DayLine>
        )}
        <Hint>Blank is no limit. 0 means sold out.</Hint>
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
  gap: 4px 8px;
  padding: 6px 8px;
`;

const Main = styled.button`
  && {
    display: flex;
    flex: 1 1 260px;
    align-items: center;
    gap: 10px;
    min-width: 0;
    min-height: 48px;
    margin: 0;
    padding: 2px;
    border: 0;
    border-radius: ${theme.radius};
    background: none;
    box-shadow: none;
    text-shadow: none;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 16px;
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
  gap: 2px;
  min-width: 0;
`;

const NameLine = styled.span`
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 2px 10px;
`;

const Name = styled.span`
  font-size: 16px;
  font-weight: 700;
  line-height: 1.25;
`;

const Price = styled.span`
  color: ${theme.ink};
  font-family: ${theme.accent};
  font-size: 13px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  white-space: nowrap;
`;

const Summary = styled.span`
  color: ${theme.inkSoft};
  font-size: 14px;
  line-height: 1.3;
`;

const Side = styled.div`
  display: flex;
  align-items: center;
  gap: 4px;
  margin-left: auto;
`;

const EditorBox = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 16px 24px;
  padding: 12px;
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
  &:nth-child(3) {
    grid-column: 1 / -1;
  }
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

const Days = styled.div`
  display: flex;
  flex-direction: column;
  gap: 8px;
`;

const DayLine = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 12px;
`;

const WeekLabel = styled.span`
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
