import React from "react";
import styled from "styled-components";

import type { AdminCopySourcesResponse } from "../../../types/api";
import { csrfToken } from "../../../lib/csrf";
import { theme } from "../theme";
import { Button, Field, Hint, Select } from "./ui";
import { Heading } from "./PickupDays";

type CopyFromProps = {
  menuId: number;
  /** null while the list is loading */
  sources: AdminCopySourcesResponse | null;
  /** On an empty menu: last week's menu comes picked, ready to copy */
  preselect: boolean;
};

export default function CopyFrom({
  menuId,
  sources,
  preselect,
}: CopyFromProps) {
  const menus = sources?.menus ?? [];
  const suggested =
    preselect && sources?.suggestedId ? String(sources.suggestedId) : "";

  return (
    <Section aria-labelledby="builder-copy-from">
      <Heading id="builder-copy-from">Copy from a past menu</Heading>
      <Form method="POST" action={`/admin/menus/${menuId}/copy_from`}>
        {/* A plain form post, not axios, so installCsrfHeader doesn't cover
            it: /admin answers 422 without the token in the body. */}
        <input
          type="hidden"
          name="authenticity_token"
          value={csrfToken() ?? ""}
        />
        <Field htmlFor="original_menu_id" label="Menu:">
          <Select
            // the default (last week's menu) is only known once the list is in
            key={sources ? "loaded" : "loading"}
            id="original_menu_id"
            name="original_menu_id"
            defaultValue={suggested}
            required
            disabled={menus.length === 0}
          >
            <option value="" disabled>
              {sources ? "Pick a menu" : "Loading menus…"}
            </option>
            {menus.map((menu) => {
              const pickupDaysLabel = menu.pickupDaysLabel || "No pickup days";
              return (
                <option key={menu.id} value={menu.id}>
                  {menu.weekId} - {menu.name} - {pickupDaysLabel} -{" "}
                  {menu.itemCount === 1 ? "1 item" : `${menu.itemCount} items`}
                </option>
              );
            })}
          </Select>
        </Field>
        <Notes>
          <NotesLegend>Copy notes</NotesLegend>
          <Checks>
            <label>
              <input
                type="checkbox"
                name="copy_subscriber_note"
                value="1"
                defaultChecked
              />
              Subscriber
            </label>
            <label>
              <input
                type="checkbox"
                name="copy_menu_note"
                value="1"
                defaultChecked
              />
              Menu
            </label>
            <label>
              <input
                type="checkbox"
                name="copy_day_of_note"
                value="1"
                defaultChecked
              />
              Day of
            </label>
          </Checks>
          <Hint>Copying won’t override an existing note.</Hint>
        </Notes>
        <Actions>
          <Button type="submit" variant="primary">
            Copy
          </Button>
          <Hint>
            Copies pickup days and shifts them into this menu’s week. Items
            already on this menu stay as they are.
          </Hint>
        </Actions>
      </Form>
    </Section>
  );
}

const Section = styled.section`
  display: flex;
  flex-direction: column;
`;

const Form = styled.form`
  && {
    display: flex;
    flex-direction: column;
    gap: 12px;
    margin: 0;
    padding: 0;
    max-width: 560px;
  }
`;

const Notes = styled.fieldset`
  && {
    display: flex;
    flex-direction: column;
    gap: 6px;
    margin: 0;
    padding: 0;
    border: 0;
    background: none;
    box-shadow: none;
  }
`;

const NotesLegend = styled.legend`
  && {
    padding: 0;
    margin: 0 0 6px;
    border: 0;
    background: none;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 14px;
    font-weight: 600;
    text-shadow: none;
    width: auto;
  }
`;

const Checks = styled.div`
  display: flex;
  flex-wrap: wrap;
  gap: 4px 20px;
  && label {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    min-height: ${theme.tap};
    margin: 0;
    color: ${theme.ink};
    font-family: ${theme.font};
    font-size: 16px;
    font-weight: 400;
    float: none;
    width: auto;
    cursor: pointer;
  }
  && input {
    width: 18px;
    height: 18px;
    margin: 0;
  }
`;

const Actions = styled.div`
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 12px;
`;
