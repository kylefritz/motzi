// Dollars as the menus, the builder and the credits page show them: "$4.35",
// "$1,234.00", and "$-4.35" for a negative (the sign after the "$").
//
// This is accounting.js's formatMoney with its defaults ("$", 2 places, ","
// thousands, "." decimal), ported so the dependency could go. It keeps that
// library's output exactly, quirks included: it rounds with
// Math.round(value * 100), so 0.615 is "$0.62" where (0.615).toFixed(2) and
// Intl.NumberFormat say "0.61"; a missing or unparseable value is "$0.00";
// and a string is read the way accounting.unformat reads one ("(4.35)" is
// -4.35, anything but digits, "-" and "." is dropped).
// test/javascript/lib/money.test.ts pins the exact strings.
export function formatMoney(value: number | string | null | undefined): string {
  const amount = toNumber(value);
  const sign = amount < 0 ? "-" : "";
  const [whole, cents] = toFixed2(Math.abs(amount)).split(".");
  const grouped = String(parseInt(whole, 10)).replace(
    /\B(?=(\d{3})+(?!\d))/g,
    ","
  );
  return `$${sign}${grouped}.${cents}`;
}

function toNumber(value: number | string | null | undefined): number {
  if (!value) return 0; // null, undefined, 0, "" and NaN
  if (typeof value === "number") return value;
  const parsed = parseFloat(
    value.replace(/\((.*)\)/, "-$1").replace(/[^0-9.-]/g, "")
  );
  return isNaN(parsed) ? 0 : parsed;
}

function toFixed2(value: number): string {
  return (Math.round(value * 100) / 100).toFixed(2);
}
