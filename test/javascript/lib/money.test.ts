import { expect, test } from "bun:test";

import { formatMoney } from "../../../app/javascript/lib/money";

// formatMoney replaced accounting.js's formatMoney. Each expected string below
// is what accounting.formatMoney returned for the same input, so prices read
// exactly as they did before the dependency went.
const cases: [number | string | null | undefined, string][] = [
  [4.35, "$4.35"],
  [0, "$0.00"],
  [12.3, "$12.30"],
  [100, "$100.00"],
  [1000, "$1,000.00"],
  [1234, "$1,234.00"],
  [1234.5, "$1,234.50"],
  [1000000, "$1,000,000.00"],
  [1000000000.125, "$1,000,000,000.13"],
  [999.995, "$1,000.00"],
  // a negative puts the sign after the "$"
  [-4.35, "$-4.35"],
  [-1234.567, "$-1,234.57"],
  [-0.005, "$-0.01"],
  [-0.001, "$-0.00"],
  // rounds with Math.round(value * 100), not toFixed or Intl
  [0.615, "$0.62"],
  [2.675, "$2.68"],
  [4.345, "$4.35"],
  [1.005, "$1.00"],
  [0.1 + 0.2, "$0.30"],
  [26 / 3, "$8.67"],
  // price / credits on the buy-credits page
  [7 / 3, "$2.33"],
  // nothing to show
  [null, "$0.00"],
  [undefined, "$0.00"],
  [NaN, "$0.00"],
  ["", "$0.00"],
  // strings are read like accounting.unformat
  ["4.35", "$4.35"],
  ["-12", "$-12.00"],
  ["$1,234.50", "$1,234.50"],
  ["(4.35)", "$-4.35"],
  ["abc", "$0.00"],
];

test.each(cases)("formatMoney(%p) is %p", (value, expected) => {
  expect(formatMoney(value)).toBe(expected);
});
