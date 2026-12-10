import React, { useEffect, useState } from "react";
import styled, { keyframes } from "styled-components";

import AddBar from "./AddBar";
import CopyFrom from "./CopyFrom";
import ItemList from "./ItemList";
import PickupDays, { Heading } from "./PickupDays";
import { Button, Card, Chip, Confirm, LinkButton } from "./ui";
import { useApi } from "../Context";
import type { BuilderMenu, Notice } from "../Context";
import type { SaveState } from "../Builder";
import { dayAndDate, shopTime } from "../lib/shopTime";
import { shortTime } from "../../../lib/dates";
import { hoverable, phone, theme } from "../theme";
import type { AdminCopySourcesResponse, AdminItem } from "../../../types/api";

type BuilderLayoutProps = {
  allItems: AdminItem[];
  menu: BuilderMenu;
  copySources: AdminCopySourcesResponse | null;
  saveState: SaveState;
  banner: string | null;
  notice: Notice | null;
  highlightId: number | null;
  onDismissBanner: () => void;
};

export default function BuilderLayout({
  allItems,
  menu,
  copySources,
  saveState,
  banner,
  notice,
  highlightId,
  onDismissBanner,
}: BuilderLayoutProps) {
  const api = useApi();
  const [confirmingClear, setConfirmingClear] = useState(false);
  // "Added…", "Removed…" float over the list, so they clear themselves.
  // Something that went wrong stays until it's dismissed.
  useEffect(() => {
    if (notice?.kind !== "ok") return;
    const timer = setTimeout(() => api.notify(null), NOTICE_MS);
    return () => clearTimeout(timer);
    // api is rebuilt every render; the notice is what this follows
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [notice]);
  const { pickupDays, leadtimeHours, menuItems } = menu;
  const count = menuItems.length;
  const isEmpty = count === 0;

  function clearAll() {
    setConfirmingClear(false);
    api.menuItem.clearAll();
    api.notify({
      kind: "ok",
      text: `Removed all ${count === 1 ? "1 item" : `${count} items`}.`,
    });
  }

  const copyFirst = isEmpty && pickupDays.length === 0;
  const copyCard = (
    <CopyCard>
      <CopyFrom menuId={menu.id} sources={copySources} preselect />
    </CopyCard>
  );

  return (
    <Root>
      {/* What this menu is right now, and whether it's saved */}
      <Strip>
        <div>
          <Facts aria-label="This menu">
            <Chip>{count === 1 ? "1 item" : `${count} items`}</Chip>
            {pickupDays.map((day) => (
              <DayChip key={day.id}>
                {dayAndDate(day.pickupAt)} · orders close{" "}
                {shopTime(day.orderDeadlineAt).toFormat("ccc")}{" "}
                {shortTime(shopTime(day.orderDeadlineAt))}
              </DayChip>
            ))}
          </Facts>
          {menu.orderingDeadlineText && (
            <MembersSee>Members see: {menu.orderingDeadlineText}</MembersSee>
          )}
        </div>
      </Strip>

      {banner && (
        <Banner role="alert">
          <span>{banner}</span>
          <LinkButton onClick={onDismissBanner}>Dismiss</LinkButton>
        </Banner>
      )}

      {/* A brand-new menu: nearly every week starts as a copy of the last
          one, pickup days included, so that offer comes first. */}
      {copyFirst && copyCard}

      <PickupDays
        pickupDays={pickupDays}
        leadtimeHours={leadtimeHours}
        defaultPickupDate={menu.defaultPickupDate}
      />

      <section aria-labelledby="builder-menu-items">
        <Heading id="builder-menu-items">Menu items</Heading>
        <Stack>
          {pickupDays.length === 0 ? (
            <NeedsDay>
              <strong>Add a pickup day first.</strong> Items go on the menu for
              the days it&rsquo;s picked up.{" "}
              <LinkButton
                onClick={() =>
                  document
                    .querySelector<HTMLInputElement>("[data-pickup-date]")
                    ?.focus()
                }
              >
                Set the date
              </LinkButton>
            </NeedsDay>
          ) : (
            <AddBar
              items={allItems}
              onMenu={menuItems.map((item) => item.itemId)}
              pickupDays={pickupDays}
            />
          )}

          {isEmpty ? (
            // The pizza kitchen's "Copy last week": only on an empty menu
            !copyFirst && copyCard
          ) : (
            <ItemList
              menuItems={menuItems}
              pickupDays={pickupDays}
              highlightId={highlightId}
            />
          )}
        </Stack>
      </section>

      {!isEmpty && (
        <More>
          <summary>More: copy from a past menu, clear all</summary>
          <MoreBody>
            <CopyFrom
              menuId={menu.id}
              sources={copySources}
              preselect={false}
            />
            <div>
              <Heading as="h3">Start over</Heading>
              {confirmingClear ? (
                <Confirm role="group" aria-label="Remove all items?">
                  <span>
                    Remove all {count === 1 ? "1 item" : `${count} items`}?
                  </span>
                  <Button variant="danger" onClick={clearAll}>
                    Remove all
                  </Button>
                  <Button onClick={() => setConfirmingClear(false)}>
                    Keep
                  </Button>
                </Confirm>
              ) : (
                <Button
                  variant="danger"
                  onClick={() => setConfirmingClear(true)}
                >
                  Clear all items
                </Button>
              )}
            </div>
          </MoreBody>
        </More>
      )}

      {/* Pinned to the bottom of the screen: what just happened (with Undo)
          and whether it's saved, wherever the list is scrolled to. */}
      <Dock>
        <Feedback role="status" $kind={notice?.kind ?? null}>
          {notice && (
            <>
              <span>{notice.text}</span>
              {notice.undo && (
                <DockLink
                  onClick={() => {
                    const { undo } = notice;
                    api.notify(null);
                    undo?.();
                  }}
                >
                  Undo
                </DockLink>
              )}
              {notice.kind === "error" && (
                <DockLink onClick={() => api.notify(null)}>Dismiss</DockLink>
              )}
            </>
          )}
        </Feedback>
        <SaveStatus role="status" aria-label="Save status" $state={saveState}>
          {saveState === "saving" && "Saving…"}
          {saveState === "saved" && "Saved"}
        </SaveStatus>
      </Dock>
    </Root>
  );
}

const NOTICE_MS = 8000;

const Root = styled.div`
  box-sizing: border-box;
  display: flex;
  flex-direction: column;
  gap: 24px;
  width: 100%;
  max-width: 1080px;
  color: ${theme.ink};
  font-family: ${theme.font};
  font-size: 16px;
  font-weight: 400;
  line-height: 1.4;
  text-align: left;

  *,
  *::before,
  *::after {
    box-sizing: border-box;
  }
`;

const MembersSee = styled.p`
  && {
    margin: 6px 0 0;
    color: ${theme.inkSoft};
    font-size: 14px;
    line-height: 1.35;
  }
`;

const Strip = styled.div`
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 8px 16px;
`;

// The same days are listed in full right below; a phone has no room to say
// it twice.
const DayChip = styled(Chip)`
  ${phone} {
    display: none;
  }
`;

const Facts = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  min-width: 0;
`;

const Dock = styled.div`
  position: fixed;
  z-index: 30;
  left: 50%;
  bottom: calc(16px + env(safe-area-inset-bottom, 0px));
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  width: max-content;
  max-width: min(560px, calc(100vw - 24px));
  transform: translateX(-50%);
  /* only the notices themselves take taps, not the gap around them */
  pointer-events: none;
  & > * {
    pointer-events: auto;
  }
  ${phone} {
    width: calc(100vw - 24px);
    align-items: stretch;
  }
`;

const fadeOut = keyframes`
  0%, 70% { opacity: 1; }
  100% { opacity: 0; }
`;

const SaveStatus = styled.div<{ $state: SaveState }>`
  display: ${({ $state }) => ($state === "idle" ? "none" : "inline-flex")};
  align-self: center;
  align-items: center;
  min-height: 26px;
  padding: 2px 12px;
  border: 1px solid ${theme.line};
  border-radius: 13px;
  background: ${theme.white};
  box-shadow: 0 1px 4px rgba(46, 41, 39, 0.12);
  color: ${({ $state }) => ($state === "saved" ? theme.success : theme.inkSoft)};
  font-family: ${theme.accent};
  font-size: 12px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
  /* "Saved" says so, then gets out of the way. Each save passes through
     "Saving…" (no animation), so the fade starts over every time. */
  animation: ${({ $state }) => ($state === "saved" ? fadeOut : "none")} 2.6s
    ease-out forwards;
  @media (prefers-reduced-motion: reduce) {
    animation: none;
  }
`;

const Banner = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px 16px;
  padding: 10px 12px;
  border: 1px solid ${theme.red};
  border-radius: ${theme.radius};
  background: ${theme.errorFill};
  color: ${theme.ink};
  font-weight: 600;
`;

const Stack = styled.div`
  display: flex;
  flex-direction: column;
  gap: 10px;
`;

const NeedsDay = styled(Card)`
  padding: 12px;
  background: ${theme.wheat};
`;

const Feedback = styled.div<{ $kind: "ok" | "error" | null }>`
  display: ${({ $kind }) => ($kind ? "flex" : "none")};
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 4px 20px;
  min-height: ${theme.tap};
  padding: 8px 14px;
  border: 1px solid
    ${({ $kind }) => ($kind === "error" ? theme.red : theme.purple)};
  border-radius: ${theme.cardRadius};
  background: ${({ $kind }) =>
    $kind === "error" ? theme.errorFill : theme.purple};
  box-shadow: 0 4px 14px rgba(46, 41, 39, 0.22);
  color: ${({ $kind }) => ($kind === "error" ? theme.ink : theme.white)};
  font-size: 15px;
  font-weight: 500;
`;

// "Undo" in the dock: a full-height target, in the notice's own colour
const DockLink = styled(LinkButton)`
  && {
    min-height: 28px;
    padding: 0 2px;
    font-family: ${theme.accent};
    font-weight: 400;
    letter-spacing: 0.05rem;
    text-transform: uppercase;
  }
  &&&,
  &&&:hover {
    color: inherit;
  }
`;

const CopyCard = styled(Card)`
  padding: 16px;
`;

const More = styled.details`
  border-top: 1px solid ${theme.line};
  padding-top: 12px;

  > summary {
    display: inline-flex;
    align-items: center;
    min-height: ${theme.tap};
    color: ${theme.purple};
    font-weight: 600;
    text-decoration: underline;
    text-underline-offset: 2px;
    cursor: pointer;
  }
  ${hoverable} {
    > summary:hover {
      color: ${theme.purpleDeep};
      text-decoration-thickness: 2px;
    }
  }
  > summary:focus-visible {
    outline: 2px solid ${theme.purple};
    outline-offset: 2px;
  }
`;

const MoreBody = styled.div`
  display: grid;
  grid-template-columns: minmax(0, 3fr) minmax(0, 2fr);
  gap: 24px;
  padding-top: 12px;
  ${phone} {
    grid-template-columns: minmax(0, 1fr);
  }
`;
