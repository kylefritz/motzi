import React, { useState } from "react";
import styled from "styled-components";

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
import { phone, theme } from "../theme";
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

  return (
    <Root>
      {/* What this menu is right now, and whether it's saved */}
      <Strip>
        <div>
          <Facts aria-label="This menu">
            <Chip>{count === 1 ? "1 item" : `${count} items`}</Chip>
            {pickupDays.map((day) => (
              <Chip key={day.id}>
                {dayAndDate(day.pickupAt)} · orders close{" "}
                {shopTime(day.orderDeadlineAt).toFormat("ccc")}{" "}
                {shortTime(shopTime(day.orderDeadlineAt))}
              </Chip>
            ))}
          </Facts>
          {menu.orderingDeadlineText && (
            <MembersSee>Members see: {menu.orderingDeadlineText}</MembersSee>
          )}
        </div>
        <SaveStatus role="status" aria-label="Save status">
          {saveState === "saving" && "Saving…"}
          {saveState === "saved" && "Saved"}
        </SaveStatus>
      </Strip>

      {banner && (
        <Banner role="alert">
          <span>{banner}</span>
          <LinkButton onClick={onDismissBanner}>Dismiss</LinkButton>
        </Banner>
      )}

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

          {/* One place for "Added…", "Removed…" and what went wrong */}
          <Feedback role="status" $kind={notice?.kind ?? null}>
            {notice && (
              <>
                <span>{notice.text}</span>
                {notice.undo && (
                  <LinkButton
                    onClick={() => {
                      const { undo } = notice;
                      api.notify(null);
                      undo?.();
                    }}
                  >
                    Undo
                  </LinkButton>
                )}
              </>
            )}
          </Feedback>

          {isEmpty ? (
            // The pizza kitchen's "Copy last week": only on an empty menu
            <CopyCard>
              <CopyFrom menuId={menu.id} sources={copySources} preselect />
            </CopyCard>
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
    </Root>
  );
}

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

const Facts = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  min-width: 0;
`;

const SaveStatus = styled.div`
  flex: 0 0 auto;
  min-width: 64px;
  min-height: 28px;
  display: flex;
  align-items: center;
  justify-content: flex-end;
  color: ${theme.inkSoft};
  font-family: ${theme.accent};
  font-size: 13px;
  letter-spacing: 0.05rem;
  text-transform: uppercase;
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
  display: ${({ $kind }) => ($kind ? "flex" : "block")};
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 12px;
  min-height: ${({ $kind }) => ($kind ? theme.tap : "0")};
  padding: ${({ $kind }) => ($kind ? "6px 12px" : "0")};
  border-radius: ${theme.radius};
  background: ${({ $kind }) =>
    $kind === "error"
      ? theme.errorFill
      : $kind === "ok"
        ? theme.wheat
        : "transparent"};
  color: ${theme.ink};
  font-size: 16px;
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
