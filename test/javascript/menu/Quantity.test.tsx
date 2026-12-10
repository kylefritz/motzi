import React from "react";
import { expect, mock, test } from "bun:test";
import { render } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import Quantity from "menu/Quantity";

test("increments and decrements within bounds", async () => {
  const user = userEvent.setup();
  const onChange = mock(() => {});
  const { container } = render(
    <Quantity defaultQuantity={1} onChange={onChange} max={3} />
  );

  // this render's own buttons, not ones another test left in the page
  const buttons = container.querySelectorAll("button");
  const minusButton = buttons[0];
  const plusButton = buttons[1];

  expect(minusButton.disabled).toBe(true);
  expect(plusButton.disabled).toBe(false);

  await user.click(plusButton);
  expect(onChange).toHaveBeenCalledWith(2);
  expect(minusButton.disabled).toBe(false);

  await user.click(minusButton);
  expect(onChange).toHaveBeenCalledWith(1);
  expect(minusButton.disabled).toBe(true);
});

test("disables increment at max", () => {
  const onChange = mock(() => {});
  const { container } = render(
    <Quantity defaultQuantity={2} onChange={onChange} max={2} />
  );

  const buttons = container.querySelectorAll("button");
  const minusButton = buttons[0];
  const plusButton = buttons[1];

  expect(minusButton.disabled).toBe(false);
  expect(plusButton.disabled).toBe(true);
});
