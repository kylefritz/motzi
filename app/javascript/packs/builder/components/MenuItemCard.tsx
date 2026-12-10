import React, { useState } from "react";
import styled from "styled-components";
import { shortDay } from "./PickupDaysPanel";
import { Button } from "./ui/Button";
import { useApi } from "../Context";
import { isNil } from "lodash";
import { formatMoney } from "accounting";
import type {
  AdminMenuItem,
  AdminMenuItemPickupDay,
  AdminPickupDay,
} from "../../../types/api";

type MenuItemCardProps = AdminMenuItem & {
  menuPickupDays: AdminPickupDay[];
};

export default function MenuItemCard({
  itemId,
  menuItemId,
  name,
  subscriber,
  marketplace,
  payWhatYouCan,
  price,
  sortOrder,
  limitType,
  weeklyLimit,
  pickupDays,
  menuPickupDays,
}: MenuItemCardProps) {
  const api = useApi();
  function handleChangeMenuType(
    menuType: "subscriber" | "marketplace",
    enabled: boolean
  ) {
    api.menuItem.update(menuItemId, { [menuType]: enabled });
  }
  function handleSortOrderChanged(sortOrder: number | null) {
    api.menuItem.update(menuItemId, { sortOrder });
  }

  return (
    <CardContent data-testid={`menu-item-card-${itemId}`}>
      <Header>
        <Name>
          <a href={`/admin/items/${itemId}`} target="_blank">
            {name}
          </a>
        </Name>
        <RightButton
          aria-label="delete"
          title="remove from menu"
          onClick={() => api.menuItem.remove(itemId)}
        >
          ×
        </RightButton>
      </Header>

      <SortOrder sortOrder={sortOrder} onChange={handleSortOrderChanged} />

      <Sub>Pickup Days</Sub>
      <LimitType
        limitType={limitType}
        onChange={(next) =>
          api.menuItem.update(menuItemId, { limitType: next })
        }
      />
      <PickupDays
        {...{
          menuItemId,
          pickupDays,
          menuPickupDays,
          showDayLimits: limitType === "day",
        }}
      />
      {limitType === "week" && (
        <Row>
          <WeeklyLimit
            key={weeklyLimit ?? "none"}
            limit={weeklyLimit}
            onSave={(next) =>
              api.menuItem.update(menuItemId, { weeklyLimit: next })
            }
          />
        </Row>
      )}

      <Sub>Menu Type</Sub>
      <MenuType
        name="Subscriber"
        enabled={subscriber}
        onChange={(enable) => handleChangeMenuType("subscriber", enable)}
      />
      <MenuType
        name="Marketplace"
        enabled={marketplace}
        onChange={(enable) => handleChangeMenuType("marketplace", enable)}
      />

      <Sub>Pricing</Sub>
      <PayWhatYouCan
        price={price}
        enabled={payWhatYouCan}
        onChange={(enabled) =>
          api.menuItem.update(menuItemId, { payWhatYouCan: enabled })
        }
      />
    </CardContent>
  );
}

function MenuType({
  name,
  enabled,
  onChange: handleChange,
}: {
  name: string;
  enabled: boolean;
  onChange: (next: boolean) => void;
}) {
  return (
    <Row>
      <label>
        <input
          type="checkbox"
          onChange={() => handleChange(!enabled)}
          checked={enabled}
        />
        <LabelText>{name}</LabelText>
      </label>
    </Row>
  );
}

function PayWhatYouCan({
  price,
  enabled,
  onChange: handleChange,
}: {
  price: number;
  enabled: boolean;
  onChange: (next: boolean) => void;
}) {
  const amount = formatMoney(price);
  return (
    <>
      <Row>
        <label>
          <input
            type="checkbox"
            onChange={() => handleChange(!enabled)}
            checked={enabled}
          />
          <LabelText>Pay what you can</LabelText>
        </label>
      </Row>
      <Help>
        {enabled
          ? `${amount} is the suggested price. Customers can pay less or more for this item.`
          : `${amount} is the minimum at checkout. Use when the money is owed to a vendor or the price has to hold.`}
      </Help>
    </>
  );
}

function SortOrder({
  sortOrder,
  onChange: handleChange,
}: {
  sortOrder: number | null;
  onChange: (next: number | null) => void;
}) {
  function handleClear(event: React.MouseEvent<HTMLAnchorElement>) {
    event.preventDefault();
    handleChange(null);
  }
  return (
    <Row>
      <label>
        <LeftLabelText>Sort Order</LeftLabelText>
        <SmallInput
          type="number"
          value={sortOrder ?? ""}
          onChange={(event) => {
            const { value, valueAsNumber } = event.target;
            handleChange(
              value === "" || Number.isNaN(valueAsNumber) ? null : valueAsNumber
            );
          }}
          placeholder="none"
        />
        {!isNil(sortOrder) && (
          <XBtn href="#" onClick={handleClear}>
            x
          </XBtn>
        )}
      </label>
    </Row>
  );
}

// Per day: each pickup day has its own limit. Per week: one limit shared by
// every pickup day (the per-day limits are kept, and come back on switching).
function LimitType({
  limitType,
  onChange: handleChange,
}: {
  limitType: "day" | "week";
  onChange: (next: "day" | "week") => void;
}) {
  return (
    <Row>
      <LeftLabelText>Limit</LeftLabelText>
      {(["day", "week"] as const).map((type) => (
        <RadioLabel key={type}>
          <input
            type="radio"
            checked={limitType === type}
            onChange={() => handleChange(type)}
          />
          <LabelText>{type === "day" ? "Per day" : "Per week"}</LabelText>
        </RadioLabel>
      ))}
    </Row>
  );
}

function WeeklyLimit({
  limit,
  onSave,
}: {
  limit: number | null;
  onSave: (next: number | null) => void;
}) {
  const [newLimit, setNewLimit] = useState<number | "">(limit ?? "");
  const hasChanged = newLimit !== (limit ?? "");

  function handleSave(event: React.MouseEvent<HTMLButtonElement>) {
    event.preventDefault();
    onSave(newLimit === "" ? null : newLimit);
  }

  return (
    <label>
      limit per week:
      <SmallInput
        aria-label="limit per week"
        value={newLimit}
        onChange={(event) => {
          const value = event.target.value;
          setNewLimit(value === "" ? "" : parseInt(value));
        }}
        placeholder="none"
      />
      {hasChanged && (
        <Button size="xs" onClick={handleSave}>
          Save
        </Button>
      )}
    </label>
  );
}

function PickupDays({
  menuItemId,
  pickupDays: itemPickupDays,
  menuPickupDays,
  showDayLimits,
}: {
  menuItemId: number;
  pickupDays: AdminMenuItemPickupDay[];
  menuPickupDays: AdminPickupDay[];
  showDayLimits: boolean;
}) {
  const api = useApi();

  function handleCheck(pickupDayId: number, isAdd: boolean) {
    console.log("menuItemId", menuItemId, "pickupDayId", pickupDayId, "isAdd", isAdd); // prettier-ignore
    const action = isAdd
      ? api.menuItemPickupDay.add
      : api.menuItemPickupDay.remove;
    action({ menuItemId, pickupDayId });
  }

  return (
    <Days>
      {menuPickupDays.map((menuPickupDay) => {
        const itemPickupDay = itemPickupDays.find(
          ({ pickupAt }) => pickupAt === menuPickupDay.pickupAt
        );
        const pickupEnabled = !!itemPickupDay;

        return (
          <Row key={menuPickupDay.id}>
            <CheckboxLabel>
              <input
                type="checkbox"
                onChange={() => handleCheck(menuPickupDay.id, !pickupEnabled)}
                checked={pickupEnabled}
              />
              <LabelText>{shortDay(menuPickupDay.pickupAt)}</LabelText>
            </CheckboxLabel>
            {itemPickupDay && showDayLimits && (
              <Limit {...{ ...itemPickupDay }} />
            )}
          </Row>
        );
      })}
    </Days>
  );
}

function Limit({ id, limit }: { id: number; limit: number | null }) {
  const api = useApi();

  const [newLimit, setNewLimit] = useState<number | "">(limit || "");
  const hasChanged = newLimit !== (limit || "");

  function handleChange(event: React.ChangeEvent<HTMLInputElement>) {
    const newValue = event.target.value;
    console.log("newValue", newValue);
    setNewLimit(newValue === "" ? "" : parseInt(newValue));
  }

  function handleSave(event: React.MouseEvent<HTMLButtonElement>) {
    event.preventDefault();
    api.menuItemPickupDay.updateLimit({ id, limit: newLimit });
  }

  return (
    <label>
      limit:
      <SmallInput value={newLimit} onChange={handleChange} placeholder="none" />
      {hasChanged && (
        <Button size="xs" onClick={handleSave}>
          Save
        </Button>
      )}
    </label>
  );
}

const Help = styled.p`
  margin-top: -6px;
  margin-bottom: 12px;
  font-size: 0.75rem;
  line-height: 1.3;
  color: #6b615b;
`;

const RightButton = styled.button`
  border: 0;
  background: transparent;
  color: #3f3a80;
  font-size: 1.2rem;
  line-height: 1;
  margin-top: -6px;
  margin-right: -6px;
  cursor: pointer;
`;

const Sub = styled.h6`
  margin-top: 0;
  margin-bottom: 0.5rem;
`;

const CheckboxLabel = styled.label`
  width: 75px;
`;

const RadioLabel = styled.label`
  margin-bottom: 0;
`;

const Row = styled.div`
  display: flex;
  margin-bottom: 12px;
`;

const Header = styled.div`
  display: flex;
  justify-content: space-between;
`;

const SmallInput = styled.input`
  margin-left: 3px;
  width: 40px;
  border: 1px dashed rgba(1, 1, 1, 0.2);
`;

const LeftLabelText = styled.span`
  padding-right: 0.5rem;
`;

const LabelText = styled.span`
  padding-left: 0.5rem;
  padding-right: 0.5rem;
`;

const XBtn = styled.a`
  padding-left: 0.5rem;
  font-weight: bold;
`;

const Days = styled.div`
  margin-top: 0.5rem;
`;

const Name = styled.div`
  font-size: 1rem;
  margin-bottom: 0.1rem;
`;

const CardContent = styled.article`
  padding: 0.8rem;
  width: 225px;
  margin-bottom: 20px;
  margin-right: 20px;
  border: 1px solid #e3e3e3;
  border-radius: 8px;
  background: #fff;
`;
