import React, { useEffect, useRef, useState } from "react";
import styled, { css, keyframes } from "styled-components";
import { formatMoney } from "accounting";

import { readdPayload, useApi } from "../Context";
import type { AdminMenuItem, AdminPickupDay } from "../../../types/api";
import { dayLabels } from "../lib/shopTime";
import {
  audiencePart,
  daysPart,
  hasLimit,
  itemDayFor,
  limitStamps,
  priceAndCredits,
  stockStamps,
} from "../lib/summary";
import { usePhone } from "../lib/usePhone";
import { hoverable, phone, theme } from "../theme";
import { Thumb } from "./AddBar";
import NumberField from "./NumberField";
import {
  Button,
  Card,
  Confirm,
  Hint,
  LinkButton,
  SectionLabel,
  Stamp,
  TextLink,
  Toggle,
  focusRing,
  visuallyHidden,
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

type Move = Pick<ItemRowProps, "onMove" | "isFirst" | "isLast">;

// What a year of weekly menus looks like (prod, 2026): 24 items copied from
// last week and barely touched. Which days an item is on and who can order it
// vary all the time (two thirds are on some days only, half are for one
// audience), so those always show. A limit is on 1 item in 500 and a fixed
// price on 1 in 80, so those show only when set, as a stamp, and are edited
// in the row's panel.
//
// With a mouse the days and audience are switches right in the row. On a
// phone the row is a summary to read, and a tap opens the switches at thumb
// size: 120 live switches in a list you scroll with the same thumb would be
// changed by accident.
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
  const isPhone = usePhone();
  const move = { onMove, isFirst, isLast };

  // just added: bring it into view (the Wheat fade is CSS)
  useEffect(() => {
    if (highlighted) {
      rowRef.current?.scrollIntoView?.({
        block: "nearest",
        behavior: "smooth",
      });
    }
  }, [highlighted]);

  return (
    <RowCard
      as="article"
      ref={rowRef}
      data-testid={`menu-item-card-${item.itemId}`}
      $highlighted={highlighted}
      $open={open}
    >
      {isPhone ? (
        <PhoneSummary
          item={item}
          pickupDays={pickupDays}
          open={open}
          onToggle={onToggle}
        />
      ) : (
        <Line>
          <Main type="button" aria-expanded={open} onClick={onToggle}>
            <Thumb item={item} size={32} />
            <MainText>
              <Name>{item.name}</Name>
              <Price>{priceAndCredits(item, formatMoney)}</Price>
            </MainText>
            <Exceptions item={item} pickupDays={pickupDays} />
          </Main>
          <Controls>
            <AudienceSwitches item={item} />
            <DaySwitches item={item} pickupDays={pickupDays} />
          </Controls>
          <Side>
            <StampSlot>
              {item.orderedCount > 0 && (
                <Stamp>{item.orderedCount} ordered</Stamp>
              )}
            </StampSlot>
            <MoveButtons item={item} {...move} />
            <MoreButton
              variant="quiet"
              aria-expanded={open}
              aria-label={open ? `Close ${item.name}` : `More for ${item.name}`}
              onClick={onToggle}
            >
              {open ? "Close" : "More"}
            </MoreButton>
          </Side>
        </Line>
      )}
      {open && (
        <Editor
          item={item}
          pickupDays={pickupDays}
          isPhone={isPhone}
          {...move}
        />
      )}
    </RowCard>
  );
}

type RowParts = { item: AdminMenuItem; pickupDays: AdminPickupDay[] };

// The phone row: everything about the item at a glance, nothing to hit by
// accident. The whole card is one button.
function PhoneSummary({
  item,
  pickupDays,
  open,
  onToggle,
}: RowParts & { open: boolean; onToggle: () => void }) {
  const labels = dayLabels(pickupDays);
  const noDays = item.pickupDays.length === 0;
  const hidden = !item.subscriber && !item.marketplace;
  const everyone = item.subscriber && item.marketplace;

  return (
    <Summary type="button" aria-expanded={open} onClick={onToggle}>
      <Thumb item={item} size={44} />
      <SummaryText>
        <Split>
          <Name>{item.name}</Name>
          <EditWord>{open ? "Close" : "Edit"}</EditWord>
        </Split>
        <Split>
          <Price>{priceAndCredits(item, formatMoney)}</Price>
          {item.orderedCount > 0 && <Stamp>{item.orderedCount} ordered</Stamp>}
        </Split>
        <Meta>
          {/* read out as words; the pips are the same thing to look at */}
          <SrOnly>{daysPart(item, pickupDays)}.</SrOnly>
          <Pips aria-hidden="true">
            {pickupDays.map((day) => (
              <Pip key={day.id} $on={Boolean(itemDayFor(item, day))}>
                {labels.get(day.id)}
              </Pip>
            ))}
          </Pips>
          {noDays && pickupDays.length > 0 ? (
            <Warn aria-hidden="true">No pickup days</Warn>
          ) : (
            <Audience $quiet={everyone} $warn={hidden}>
              {audiencePart(item)}
            </Audience>
          )}
          {noDays && pickupDays.length > 0 && (
            <SrOnly>{audiencePart(item)}</SrOnly>
          )}
        </Meta>
        <Exceptions item={item} pickupDays={pickupDays} />
      </SummaryText>
    </Summary>
  );
}

// The exceptions, stamped: a limit, a fixed price. Most rows have none.
function Exceptions({ item, pickupDays }: RowParts) {
  const stamps = [
    ...limitStamps(item, pickupDays),
    ...stockStamps(item),
    ...(item.payWhatYouCan ? [] : ["Fixed price"]),
  ];
  if (stamps.length === 0) return null;
  return (
    <Stamps>
      {stamps.map((text) => (
        <Stamp key={text} $fill>
          {text}
        </Stamp>
      ))}
    </Stamps>
  );
}

function AudienceSwitches({
  item,
  big = false,
}: {
  item: AdminMenuItem;
  big?: boolean;
}) {
  const api = useApi();
  const { menuItemId } = item;
  const size = big ? { check: true, block: true } : { small: true };
  return (
    <Cluster
      $big={big}
      $columns={2}
      role="group"
      aria-label={`Who can order ${item.name}`}
    >
      <Toggle
        {...size}
        ariaLabel="Subscribers"
        title="Subscribers can order it"
        checked={item.subscriber}
        onChange={(subscriber) =>
          api.menuItem.update(menuItemId, { subscriber })
        }
      >
        {big ? "Subscribers" : "Subs"}
      </Toggle>
      <Toggle
        {...size}
        ariaLabel="Marketplace"
        title="Marketplace customers can order it"
        checked={item.marketplace}
        onChange={(marketplace) =>
          api.menuItem.update(menuItemId, { marketplace })
        }
      >
        {big ? "Marketplace" : "Mkt"}
      </Toggle>
      {!item.subscriber && !item.marketplace && (
        <Warn $wide>Hidden from everyone</Warn>
      )}
    </Cluster>
  );
}

function DaySwitches({
  item,
  pickupDays,
  big = false,
}: RowParts & { big?: boolean }) {
  const api = useApi();
  const { menuItemId } = item;
  const labels = dayLabels(pickupDays);
  const size = big ? { check: true, block: true } : { small: true };

  function handleDay(pickupDayId: number, isAdd: boolean) {
    console.log("menuItemId", menuItemId, "pickupDayId", pickupDayId, "isAdd", isAdd); // prettier-ignore
    const action = isAdd
      ? api.menuItemPickupDay.add
      : api.menuItemPickupDay.remove;
    action({ menuItemId, pickupDayId });
  }

  return (
    <Cluster
      $big={big}
      $columns={Math.min(pickupDays.length, 4)}
      role="group"
      aria-label={`Pickup days for ${item.name}`}
    >
      {pickupDays.map((pickupDay) => (
        <Toggle
          key={pickupDay.id}
          {...size}
          checked={Boolean(itemDayFor(item, pickupDay))}
          onChange={(on) => handleDay(pickupDay.id, on)}
        >
          {labels.get(pickupDay.id) || ""}
        </Toggle>
      ))}
    </Cluster>
  );
}

function MoveButtons({
  item,
  onMove,
  isFirst,
  isLast,
  words = false,
}: Move & { item: AdminMenuItem; words?: boolean }) {
  const reorderHint = onMove ? undefined : "Show all items to change the order";
  return (
    <>
      <Button
        variant={words ? "outline" : "quiet"}
        aria-label={`Move ${item.name} up`}
        title={reorderHint ?? "Move up"}
        disabled={!onMove || isFirst}
        onClick={() => onMove?.(-1)}
      >
        {words ? "Move up" : "↑"}
      </Button>
      <Button
        variant={words ? "outline" : "quiet"}
        aria-label={`Move ${item.name} down`}
        title={reorderHint ?? "Move down"}
        disabled={!onMove || isLast}
        onClick={() => onMove?.(1)}
      >
        {words ? "Move down" : "↓"}
      </Button>
    </>
  );
}

// A limit is the exception, so it starts as one line ("No limit") with a way
// to add one. Per day: each pickup day the item is on has its own. Per week:
// one shared by every day (the per-day ones are kept and come back).
function LimitEditor({ item, pickupDays }: RowParts) {
  const api = useApi();
  const { menuItemId } = item;
  const limited = hasLimit(item);
  const [editing, setEditing] = useState(limited);
  const labels = dayLabels(pickupDays);
  const offered = pickupDays.flatMap((day) => {
    const itemDay = itemDayFor(item, day);
    return itemDay ? [{ label: labels.get(day.id) || "", itemDay }] : [];
  });

  if (!limited && !editing) {
    return (
      <Group>
        <SectionLabel>Limit</SectionLabel>
        <Chips>
          <Plain>No limit</Plain>
          <Button onClick={() => setEditing(true)}>Add a limit</Button>
        </Chips>
      </Group>
    );
  }

  function clear() {
    if (item.limitType === "week") {
      if (item.weeklyLimit !== null) {
        api.menuItem.update(menuItemId, { weeklyLimit: null });
      }
    } else {
      offered.forEach(({ itemDay }) => {
        if (itemDay.limit !== null) {
          api.menuItemPickupDay.updateLimit({ id: itemDay.id, limit: null });
        }
      });
    }
    setEditing(false);
  }

  return (
    <Group>
      <SectionLabel>Limit</SectionLabel>
      <LimitFields>
        {item.limitType === "week" ? (
          <LimitField>
            <span>All week</span>
            <NumberField
              label="limit per week"
              // just asked for: ready to type
              autoFocus={!limited}
              value={item.weeklyLimit}
              onSave={(weeklyLimit) =>
                api.menuItem.update(menuItemId, { weeklyLimit })
              }
            />
          </LimitField>
        ) : (
          offered.map(({ label, itemDay }, index) => (
            <LimitField key={itemDay.pickupDayId}>
              <span>{label}</span>
              <NumberField
                label={`${label} limit`}
                autoFocus={!limited && index === 0}
                value={itemDay.limit}
                // id 0: just switched on, its row isn't back from the server
                disabled={itemDay.id === 0}
                onSave={(limit) =>
                  api.menuItemPickupDay.updateLimit({ id: itemDay.id, limit })
                }
              />
            </LimitField>
          ))
        )}
      </LimitFields>
      {item.limitType === "day" && offered.length === 0 ? (
        <Hint>Put it on a pickup day first: each day has its own limit.</Hint>
      ) : (
        <Hint>How many can be ordered. Blank is no limit; 0 is sold out.</Hint>
      )}
      <Links>
        <LinkButton onClick={clear}>
          {limited ? "Remove the limit" : "No limit after all"}
        </LinkButton>
        {/* never used on a weekly menu so far, so it's a link, not a switch */}
        {(pickupDays.length > 1 || item.limitType === "week") && (
          <LinkButton
            onClick={() =>
              api.menuItem.update(menuItemId, {
                limitType: item.limitType === "day" ? "week" : "day",
              })
            }
          >
            {item.limitType === "day"
              ? "One limit for the whole week"
              : "A limit for each day"}
          </LinkButton>
        )}
      </Links>
    </Group>
  );
}

// Stock: how many there are across every menu (the Dana Bechert cups), shop
// sales included. The field shows what's left now; typing a number says "we
// have this many now" (after selling some in the shop), and online orders
// count down from it. Blank is no stock count.
function StockEditor({ item }: Pick<RowParts, "item">) {
  const api = useApi();
  const [editing, setEditing] = useState(item.stock != null);

  if (item.stock == null && !editing) {
    return (
      <Group>
        <SectionLabel>Stock</SectionLabel>
        <Chips>
          <Plain>Not counted</Plain>
          <Button onClick={() => setEditing(true)}>Count stock</Button>
        </Chips>
      </Group>
    );
  }

  return (
    <Group>
      <SectionLabel>Stock</SectionLabel>
      <LimitFields>
        <LimitField>
          <span>On hand</span>
          <NumberField
            label="on hand, every menu"
            placeholder="not counted"
            autoFocus={item.stock == null}
            value={item.stockLeft}
            onSave={(stock) => api.item.setStock(item.itemId, stock)}
          />
        </LimitField>
      </LimitFields>
      <Hint>
        Shared by every menu it&rsquo;s on. Online orders count down from here;
        after selling some in the shop, type what&rsquo;s left.
      </Hint>
      <Links>
        <LinkButton
          onClick={() => {
            if (item.stock != null) api.item.setStock(item.itemId, null);
            setEditing(false);
          }}
        >
          {item.stock != null ? "Stop counting" : "Don't count after all"}
        </LinkButton>
      </Links>
    </Group>
  );
}

function Editor({
  item,
  pickupDays,
  isPhone,
  ...move
}: RowParts & Move & { isPhone: boolean }) {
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
      {/* with a mouse these two are switches in the row itself */}
      {isPhone && (
        <>
          <Group>
            <SectionLabel>Pickup days</SectionLabel>
            <DaySwitches item={item} pickupDays={pickupDays} big />
          </Group>
          <Group>
            <SectionLabel>Who can order</SectionLabel>
            <AudienceSwitches item={item} big />
          </Group>
        </>
      )}

      <LimitEditor item={item} pickupDays={pickupDays} />
      <StockEditor item={item} />

      <Group>
        <SectionLabel>Price</SectionLabel>
        <Chips>
          <Toggle
            check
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

      {isPhone && (
        <Group>
          <SectionLabel>Place on the menu</SectionLabel>
          <Pair>
            <MoveButtons item={item} {...move} words />
          </Pair>
          {!move.onMove && <Hint>Show all items to change the order.</Hint>}
        </Group>
      )}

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

const RowCard = styled(Card)<{ $highlighted: boolean; $open: boolean }>`
  /* the open row is the one being worked on */
  border-color: ${({ $open }) => ($open ? theme.purple : theme.line)};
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
  align-items: center;
  gap: 4px 12px;
  padding: 4px 6px;
`;

// A row's name is a button with no button chrome: every state is set here.
const plainButton = css`
  && {
    margin: 0;
    border: 0;
    background: none;
    box-shadow: none;
    text-shadow: none;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 14px;
    font-weight: 400;
    line-height: 1.3;
    letter-spacing: 0;
    text-align: left;
    text-transform: none;
    cursor: pointer;
    transition: background-color 120ms ease;
  }
  &&:hover,
  &&:focus,
  &&:active {
    background-image: none;
    box-shadow: none;
    color: ${theme.ink};
  }
  &&:active {
    background-color: ${theme.wheatSoft};
  }
  ${hoverable} {
    &&:hover {
      background-color: ${theme.wheatSoft};
    }
  }
  &&:focus-visible {
    ${focusRing}
  }
`;

const Main = styled.button`
  ${plainButton}
  && {
    display: flex;
    flex: 1 1 150px;
    align-items: center;
    gap: 8px;
    min-width: 0;
    min-height: 36px;
    padding: 2px;
    border-radius: ${theme.radius};
  }
`;

const Summary = styled.button`
  ${plainButton}
  && {
    display: flex;
    align-items: flex-start;
    gap: 10px;
    width: 100%;
    min-height: 64px;
    padding: 10px;
    border-radius: ${theme.cardRadius};
    -webkit-tap-highlight-color: transparent;
  }
`;

const MainText = styled.span`
  display: flex;
  flex-direction: column;
  min-width: 0;
`;

const SummaryText = styled.span`
  display: flex;
  flex: 1 1 auto;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
`;

const Name = styled.span`
  font-size: 14px;
  font-weight: 700;
  line-height: 1.25;
  ${phone} {
    font-size: 16px;
  }
`;

const Price = styled.span`
  color: ${theme.ink};
  font-family: ${theme.accent};
  font-size: 12px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  white-space: nowrap;
  ${phone} {
    font-size: 13px;
  }
`;

const Meta = styled.span`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 10px;
  margin-top: 4px;
`;

const Pips = styled.span`
  display: inline-flex;
  gap: 3px;
`;

// A pickup day, on or off. Every row has the same pips in the same place, so
// "what's on Saturday" is a glance down the column.
const Pip = styled.span<{ $on: boolean }>`
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 36px;
  height: 21px;
  padding: 0 5px;
  border-radius: ${theme.radius};
  background: ${({ $on }) => ($on ? theme.wheat : "transparent")};
  box-shadow: inset 0 0 0 1px
    ${({ $on }) => ($on ? theme.wheatDeep : theme.line)};
  color: ${({ $on }) => ($on ? theme.purple : theme.faint)};
  font-family: ${theme.accent};
  font-size: 12px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  text-decoration: ${({ $on }) => ($on ? "none" : "line-through")};
  white-space: nowrap;
`;

const Audience = styled.span<{ $quiet: boolean; $warn: boolean }>`
  color: ${({ $quiet, $warn }) =>
    $warn ? theme.red : $quiet ? theme.inkSoft : theme.ink};
  font-size: 14px;
  font-weight: ${({ $quiet }) => ($quiet ? 400 : 600)};
`;

const Warn = styled.span<{ $wide?: boolean }>`
  ${({ $wide }) => $wide && "grid-column: 1 / -1;"}
  color: ${theme.red};
  font-size: 14px;
  font-weight: 600;
`;

const SrOnly = styled.span`
  ${visuallyHidden}
`;

const Stamps = styled.span`
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  ${phone} {
    margin-top: 5px;
  }
`;

const Split = styled.span`
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
`;

const EditWord = styled.span`
  flex: 0 0 auto;
  padding-top: 1px;
  color: ${theme.purple};
  font-family: ${theme.accent};
  font-size: 13px;
  letter-spacing: 0.05rem;
  text-align: right;
  text-transform: uppercase;
`;

const Side = styled.div`
  display: flex;
  align-items: center;
  gap: 2px;
  margin-left: auto;
`;

const Controls = styled.div`
  display: flex;
  align-items: center;
  gap: 6px 16px;
`;

// In the row: a tight run of small switches. In the panel on a phone: equal
// switches across the full width, one thumb-sized row.
const Cluster = styled.div<{ $big: boolean; $columns: number }>`
  ${({ $big, $columns }) =>
    $big
      ? css`
          display: grid;
          grid-template-columns: repeat(
            ${Math.max($columns, 1)},
            minmax(0, 1fr)
          );
          gap: 6px;
        `
      : css`
          display: flex;
          align-items: center;
          gap: 4px;
          & > label {
            min-width: 54px;
          }
        `}
`;

const StampSlot = styled.span`
  display: inline-flex;
  justify-content: flex-end;
  min-width: 92px;
`;

const EditorBox = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 14px 24px;
  padding: 12px;
  border-top: 1px solid ${theme.line};
  ${phone} {
    grid-template-columns: minmax(0, 1fr);
    gap: 18px;
    padding: 14px 10px 12px;
  }
`;

const Group = styled.div`
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-width: 0;
  && > h4 {
    margin-bottom: 0;
  }
`;

const Chips = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
`;

const Links = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 0 20px;
  font-size: 15px;
  ${phone} {
    & > button {
      min-height: 32px;
    }
  }
`;

const MoreButton = styled(Button)`
  && {
    min-width: 58px;
  }
`;

const Pair = styled.div`
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 6px;
`;

const Plain = styled.span`
  margin-right: 4px;
  color: ${theme.ink};
  font-size: 15px;
`;

const LimitFields = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 8px 12px;
`;

const LimitField = styled.label`
  && {
    display: flex;
    flex-direction: column;
    gap: 3px;
    float: none;
    width: auto;
    margin: 0;
    padding: 0;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 14px;
    font-weight: 600;
    line-height: 1.3;
  }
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
