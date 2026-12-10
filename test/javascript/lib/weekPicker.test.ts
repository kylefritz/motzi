import { afterEach, describe, expect, test } from "bun:test";

import {
  WeekPicker,
  enhanceAll,
  monthRows,
  monthKey,
  rangeLabel,
  shiftMonths,
  sundayOf,
  weekMonth,
} from "../../../app/javascript/lib/weekPicker";

// Options as WeekPicker.option renders them (app/models/week_picker.rb).
interface Opt {
  id: string;
  sunday: string;
  disabled?: boolean;
  note?: string;
  reason?: string;
  taken?: string;
  selected?: boolean;
}

function mount(
  opts: Opt[],
  attrs: Record<string, string> = {},
  extraHtml = ""
): HTMLSelectElement {
  const options = opts
    .map((o) => {
      const data = [`data-sunday="${o.sunday}"`];
      if (o.note) data.push(`data-note="${o.note}"`);
      if (o.reason) data.push(`data-reason="${o.reason}"`);
      if (o.taken) data.push(`data-taken="${o.taken}"`);
      return `<option value="${o.id}" ${data.join(" ")}${o.disabled ? " disabled" : ""}${o.selected ? " selected" : ""}>${o.id}</option>`;
    })
    .join("");
  const attrHtml = Object.entries(attrs)
    .map(([k, v]) => ` ${k}='${v}'`)
    .join("");
  document.body.innerHTML = `${extraHtml}<form><label for="week_week_id">Week</label><select name="week[week_id]" id="week_week_id" data-week-picker="true" data-this-week="2026-12-06"${attrHtml}>${options}</select></form>`;
  return document.querySelector("select")!;
}

// Dec 2026 into Jan 2027: 26w50 is this week, 26w53 and 27w01 straddle New Year.
const WEEKS: Opt[] = [
  { id: "26w50", sunday: "2026-12-06" },
  {
    id: "26w51",
    sunday: "2026-12-13",
    disabled: true,
    note: "pizza week",
    reason: "Already has a pizza week",
  },
  { id: "26w52", sunday: "2026-12-20", selected: true },
  { id: "26w53", sunday: "2026-12-27" },
  { id: "27w01", sunday: "2027-01-03" },
  { id: "27w02", sunday: "2027-01-10" },
];

function key(picker: WeekPicker, k: string) {
  const KeyboardEventCtor = document.defaultView!.KeyboardEvent;
  picker.list.dispatchEvent(
    new KeyboardEventCtor("keydown", { key: k, bubbles: true })
  );
}

function row(picker: WeekPicker, sunday: string): HTMLElement {
  return picker.list.querySelector<HTMLElement>(`[data-sunday="${sunday}"]`)!;
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("date helpers", () => {
  test("rangeLabel matches WeekPicker.range_label", () => {
    expect(rangeLabel("2026-12-13")).toBe("Sun Dec 13 – Sat Dec 19");
    expect(rangeLabel("2026-12-27")).toBe("Sun Dec 27 – Sat Jan 2");
  });

  test("sundayOf finds the Sunday on or before", () => {
    expect(sundayOf("2026-12-10")).toBe("2026-12-06");
    expect(sundayOf("2026-12-06")).toBe("2026-12-06");
    expect(sundayOf("2027-01-01")).toBe("2026-12-27");
  });

  test("monthRows covers the month Sunday to Saturday", () => {
    expect(monthRows(monthKey("2026-12-01"))).toEqual([
      "2026-11-29",
      "2026-12-06",
      "2026-12-13",
      "2026-12-20",
      "2026-12-27",
    ]);
    // February 2026 starts on a Sunday and fills exactly four rows.
    expect(monthRows(monthKey("2026-02-01"))).toEqual([
      "2026-02-01",
      "2026-02-08",
      "2026-02-15",
      "2026-02-22",
    ]);
  });

  test("a week belongs to its Thursday's month", () => {
    expect(weekMonth("2026-11-29")).toBe(monthKey("2026-12-01"));
    expect(weekMonth("2026-12-27")).toBe(monthKey("2026-12-01"));
    expect(weekMonth("2027-01-03")).toBe(monthKey("2027-01-01"));
  });

  test("shiftMonths keeps the day of the month", () => {
    expect(shiftMonths("2026-12-20", 1)).toBe("2027-01-17");
    expect(shiftMonths("2027-01-31", 1)).toBe("2027-02-28");
    expect(shiftMonths("2026-12-20", -1)).toBe("2026-11-15");
  });

  test("whole weeks across a spring DST change stay on Sundays", () => {
    expect(monthRows(monthKey("2026-03-01"))).toContain("2026-03-08");
    expect(sundayOf("2026-03-09")).toBe("2026-03-08");
  });
});

describe("WeekPicker", () => {
  test("replaces the select with a hidden input of the same name", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    expect(document.querySelector("select")).toBeNull();
    const input = document.querySelector<HTMLInputElement>(
      "input[type=hidden][name='week[week_id]']"
    )!;
    expect(input.value).toBe("26w52");
    expect(picker.summary.id).toBe("week_week_id");
    expect(picker.summary.textContent).toContain(
      "Week of Sun Dec 20 – Sat Dec 26"
    );
    expect(picker.summary.textContent).toContain("26w52");
    expect(picker.summary.getAttribute("aria-labelledby")).toContain(
      document.querySelector("label")!.id
    );
  });

  test("submits the picked week id with the form", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    row(picker, "2026-12-27").click();
    const data = new document.defaultView!.FormData(
      document.querySelector("form")!
    );
    expect(data.get("week[week_id]")).toBe("26w53");
    expect(picker.panel.hidden).toBe(true);
  });

  test("renders the month as Sun–Sat rows with this week and the selection marked", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    expect(picker.panel.hidden).toBe(false);
    expect(picker.root.querySelector(".week-picker-title")!.textContent).toBe(
      "December 2026"
    );
    const rows = picker.list.querySelectorAll("[role=option]");
    expect(rows.length).toBe(5);
    expect(
      Array.from(rows[0].querySelectorAll(".week-picker-day")).map(
        (d) => d.textContent
      )
    ).toEqual(["29", "30", "1", "2", "3", "4", "5"]);

    const thisWeek = row(picker, "2026-12-06");
    expect(thisWeek.textContent).toContain("This week");
    expect(thisWeek.getAttribute("aria-label")).toContain("this week");

    const selected = row(picker, "2026-12-20");
    expect(selected.getAttribute("aria-selected")).toBe("true");
    expect(selected.classList.contains("is-selected")).toBe(true);
    expect(picker.list.getAttribute("aria-activedescendant")).toBe(selected.id);
  });

  test("each offered week carries its id in the margin label", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    const label = (sunday: string) =>
      row(picker, sunday).querySelector(".week-picker-id")!;

    // CSS shows the label on hover; every row has one, in the first column.
    for (const [sunday, id] of [
      ["2026-12-06", "26w50"],
      ["2026-12-13", "26w51"],
      ["2026-12-27", "26w53"],
    ]) {
      expect(row(picker, sunday).dataset.weekId).toBe(id);
      expect(row(picker, sunday).firstElementChild).toBe(label(sunday));
      expect(label(sunday).textContent).toBe(id);
      expect(label(sunday).getAttribute("aria-hidden")).toBe("true");
    }

    // The selected week's label stays visible (CSS: .is-selected), and it
    // moves with the pick.
    const selected = picker.list.querySelector(".is-selected")!;
    expect(selected.querySelector(".week-picker-id")!.textContent).toBe(
      "26w52"
    );
    picker.select("2026-12-27");
    expect(
      picker.list.querySelector(".is-selected .week-picker-id")!.textContent
    ).toBe("26w53");

    // A week the server didn't offer has no id, so its label is empty.
    expect(row(picker, "2026-11-29").dataset.weekId).toBeUndefined();
    expect(label("2026-11-29").textContent).toBe("");

    // The weekday header reserves the same margin column.
    const header = picker.root.querySelector(".week-picker-weekdays")!;
    expect(header.children.length).toBe(9);
    expect(header.children[0].textContent).toBe("");
    expect(header.children[1].textContent).toBe("Sun");
  });

  test("disabled weeks show why and can't be picked", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    const taken = row(picker, "2026-12-13");
    expect(taken.getAttribute("aria-disabled")).toBe("true");
    expect(taken.title).toBe("Already has a pizza week");
    expect(taken.getAttribute("aria-label")).toContain(
      "unavailable: Already has a pizza week"
    );
    expect(taken.textContent).toContain("pizza week");
    taken.click();
    expect(picker.input.value).toBe("26w52");

    // Weeks the server didn't offer: before this week is the past.
    const past = row(picker, "2026-11-29");
    expect(past.classList.contains("is-past")).toBe(true);
    expect(past.title).toBe("In the past");
  });

  test("arrows move by week, PageUp/PageDown by month, Enter selects", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    expect(picker.active).toBe("2026-12-20");

    key(picker, "ArrowDown");
    expect(picker.active).toBe("2026-12-27");
    key(picker, "ArrowDown");
    expect(picker.active).toBe("2027-01-03");
    expect(picker.root.querySelector(".week-picker-title")!.textContent).toBe(
      "January 2027"
    );
    key(picker, "ArrowUp");
    expect(picker.active).toBe("2026-12-27");

    key(picker, "PageUp");
    expect(picker.active).toBe("2026-11-29"); // clamped to the first row shown
    key(picker, "ArrowDown");
    key(picker, "ArrowDown");
    expect(picker.active).toBe("2026-12-13");

    key(picker, "Enter"); // disabled: stays open, keeps the old pick
    expect(picker.input.value).toBe("26w52");
    expect(picker.panel.hidden).toBe(false);

    key(picker, "PageDown");
    expect(picker.active).toBe("2027-01-10");
    key(picker, "Enter");
    expect(picker.input.value).toBe("27w02");
    expect(picker.panel.hidden).toBe(true);
    expect(document.activeElement).toBe(picker.summary);
  });

  test("Escape closes without changing the pick", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    key(picker, "ArrowDown");
    key(picker, "Escape");
    expect(picker.panel.hidden).toBe(true);
    expect(picker.input.value).toBe("26w52");
  });

  test("month arrows stop at the offered range", () => {
    mount(WEEKS);
    const [picker] = enhanceAll();
    picker.open();
    const [prev, next] = Array.from(
      picker.root.querySelectorAll<HTMLButtonElement>(".week-picker-nav")
    );
    expect(prev.disabled).toBe(true);
    next.click();
    expect(picker.viewMonth).toBe(monthKey("2027-01-01"));
    expect(next.disabled).toBe(true);
  });

  test("data-open starts with the calendar open", () => {
    mount(WEEKS, { "data-open": "true" });
    const [picker] = enhanceAll();
    expect(picker.panel.hidden).toBe(false);
    expect(picker.summary.getAttribute("aria-expanded")).toBe("true");
  });

  test("with a type source, weeks taken by the chosen type are disabled and follow changes", () => {
    const typeSelect = `<select id="menu_menu_type"><option value="regular" selected>Regular</option><option value="preorder">Pre-order</option></select>`;
    mount(
      [
        {
          id: "26w50",
          sunday: "2026-12-06",
          taken: "preorder",
          note: "has preorder",
        },
        {
          id: "26w51",
          sunday: "2026-12-13",
          taken: "regular",
          disabled: true,
          note: "has regular",
        },
        { id: "26w52", sunday: "2026-12-20" },
      ],
      {
        "data-type-source": "menu_menu_type",
        "data-type-names": JSON.stringify({
          preorder: "pre-order",
          regular: "regular",
        }),
      },
      typeSelect
    );
    // the server picked 26w50, the first week free for a regular menu
    document.querySelector<HTMLOptionElement>(
      "option[value='26w50']"
    )!.selected = true;
    const [picker] = enhanceAll();
    picker.open();
    expect(picker.input.value).toBe("26w50");
    expect(row(picker, "2026-12-13").title).toBe("Has a regular menu");
    expect(row(picker, "2026-12-06").getAttribute("aria-disabled")).toBeNull();

    const type = document.getElementById("menu_menu_type") as HTMLSelectElement;
    type.value = "preorder";
    type.dispatchEvent(new document.defaultView!.Event("change"));

    expect(row(picker, "2026-12-06").title).toBe("Has a pre-order menu");
    expect(row(picker, "2026-12-13").getAttribute("aria-disabled")).toBeNull();
    // the picked week became taken, so the pick jumps to the first free week
    expect(picker.input.value).toBe("26w51");
  });

  test("leaves selects without data-week-picker alone", () => {
    document.body.innerHTML = `<select name="x"><option>1</option></select>`;
    expect(enhanceAll()).toEqual([]);
    expect(document.querySelector("select")).not.toBeNull();
  });
});
