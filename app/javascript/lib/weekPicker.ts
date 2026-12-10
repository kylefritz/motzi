// The week picker: a month calendar where you pick a whole Sunday–Saturday
// week. The server renders a plain <select data-week-picker> of the weeks a
// form allows (WeekPicker in app/models/week_picker.rb); this turns it into
// the calendar and a hidden input with the same name, so forms and
// controllers don't change. Without JS the select still works.
//
// Week ids ("26w51") only come from the server: each option carries its
// Sunday's date (data-sunday), and the calendar finds weeks by that date. The
// date math here is plain calendar arithmetic on UTC dates (no time zones).
//
// Select data attributes:
//   data-this-week    Sunday of this week ("2026-12-06"), marked "This week"
//   data-type-source  id of a menu-type <select>; weeks whose data-taken has
//                     its value are disabled, and change with it
//   data-type-names   JSON names for the "Has a … menu" reason
//   data-open         start with the calendar open
// Option data attributes: data-sunday, data-note (shown on the row),
// data-reason (why a disabled option can't be picked), data-taken (types).

export interface PickerWeek {
  id: string;
  sunday: string;
  note: string | null;
  reason: string | null;
  disabled: boolean;
  taken: string[];
}

const DAY_MS = 86_400_000;
const MONTHS = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
];
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

/** "2026-12-13" → a Date at UTC midnight */
export function parseDate(iso: string): Date {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d));
}

export function formatDate(date: Date): string {
  return date.toISOString().slice(0, 10);
}

export function addDays(iso: string, days: number): string {
  return formatDate(new Date(parseDate(iso).getTime() + days * DAY_MS));
}

/** The Sunday on or before a date. */
export function sundayOf(iso: string): string {
  return addDays(iso, -parseDate(iso).getUTCDay());
}

/** "Sun Dec 13" */
function shortDay(iso: string): string {
  const d = parseDate(iso);
  return `${WEEKDAYS[d.getUTCDay()]} ${MONTHS[d.getUTCMonth()].slice(0, 3)} ${d.getUTCDate()}`;
}

/** "Sun Dec 13 – Sat Dec 19", matching WeekPicker.range_label */
export function rangeLabel(sunday: string): string {
  return `${shortDay(sunday)} – ${shortDay(addDays(sunday, 6))}`;
}

/** A month as year * 12 + month (0-based), so months compare and add. */
export type MonthKey = number;

export function monthKey(iso: string): MonthKey {
  const d = parseDate(iso);
  return d.getUTCFullYear() * 12 + d.getUTCMonth();
}

/** A week belongs to the month its Thursday is in (where most of it falls). */
export function weekMonth(sunday: string): MonthKey {
  return monthKey(addDays(sunday, 4));
}

export function monthTitle(key: MonthKey): string {
  return `${MONTHS[key % 12]} ${Math.floor(key / 12)}`;
}

/** The Sundays of the calendar rows that show a month, 4 to 6 of them. */
export function monthRows(key: MonthKey): string[] {
  const year = Math.floor(key / 12);
  const month = key % 12;
  const first = formatDate(new Date(Date.UTC(year, month, 1)));
  const last = formatDate(new Date(Date.UTC(year, month + 1, 0)));
  const rows: string[] = [];
  for (let s = sundayOf(first); s <= last; s = addDays(s, 7)) rows.push(s);
  return rows;
}

/** The Sunday of the week holding the same day of the month, months away. */
export function shiftMonths(sunday: string, months: number): string {
  const d = parseDate(sunday);
  const target = new Date(
    Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + months, 1)
  );
  const daysInTarget = new Date(
    Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)
  ).getUTCDate();
  target.setUTCDate(Math.min(d.getUTCDate(), daysInTarget));
  return sundayOf(formatDate(target));
}

export function readWeeks(select: HTMLSelectElement): PickerWeek[] {
  return Array.from(select.options)
    .filter((o) => o.value && o.dataset.sunday)
    .map((o) => ({
      id: o.value,
      sunday: o.dataset.sunday as string,
      note: o.dataset.note || null,
      reason: o.dataset.reason || null,
      disabled: o.disabled,
      taken: (o.dataset.taken || "").split(",").filter(Boolean),
    }))
    .sort((a, b) => (a.sunday < b.sunday ? -1 : 1));
}

let pickerCount = 0;

export class WeekPicker {
  readonly root: HTMLDivElement;
  readonly input: HTMLInputElement;
  readonly summary: HTMLButtonElement;
  readonly panel: HTMLDivElement;
  readonly list: HTMLDivElement;
  private readonly title: HTMLDivElement;
  private readonly prevButton: HTMLButtonElement;
  private readonly nextButton: HTMLButtonElement;
  private readonly uid: string;
  private readonly weeks: PickerWeek[];
  private readonly bySunday: Map<string, PickerWeek>;
  private readonly thisWeek: string | null;
  private readonly typeSource: HTMLSelectElement | null;
  private readonly typeNames: Record<string, string>;
  private readonly minMonth: MonthKey;
  private readonly maxMonth: MonthKey;
  selected: string | null;
  active: string;
  viewMonth: MonthKey;

  constructor(select: HTMLSelectElement) {
    const doc = select.ownerDocument;
    this.uid = `week-picker-${++pickerCount}`;
    this.weeks = readWeeks(select);
    this.bySunday = new Map(this.weeks.map((w) => [w.sunday, w]));
    this.thisWeek = select.dataset.thisWeek || null;
    const sourceId = select.dataset.typeSource;
    this.typeSource = sourceId
      ? (doc.getElementById(sourceId) as HTMLSelectElement | null)
      : null;
    this.typeNames = select.dataset.typeNames
      ? JSON.parse(select.dataset.typeNames)
      : {};

    const chosen = select.selectedIndex >= 0 ? select.value : "";
    this.selected =
      this.weeks.find((w) => w.id === chosen)?.sunday ??
      this.weeks.find((w) => !this.reasonFor(w.sunday))?.sunday ??
      null;

    const ends = this.weeks.map((w) => w.sunday);
    if (this.thisWeek) ends.push(this.thisWeek);
    if (ends.length === 0) ends.push(sundayOf(formatDate(new Date())));
    ends.sort();
    this.minMonth = weekMonth(ends[0]);
    this.maxMonth = weekMonth(ends[ends.length - 1]);
    this.active = this.selected ?? this.weeks[0]?.sunday ?? ends[0];
    this.viewMonth = weekMonth(this.active);

    // The hidden input keeps the select's name; the summary button takes its
    // id so the field's <label for> still points at the control.
    const labelEl = select.id
      ? doc.querySelector<HTMLLabelElement>(`label[for="${select.id}"]`)
      : null;
    if (labelEl && !labelEl.id) labelEl.id = `${this.uid}-label`;

    this.root = doc.createElement("div");
    this.root.className = "week-picker";

    this.input = doc.createElement("input");
    this.input.type = "hidden";
    this.input.name = select.name;
    if (select.id) this.input.id = `${select.id}_value`;

    this.summary = doc.createElement("button");
    this.summary.type = "button";
    this.summary.className = "week-picker-summary";
    if (select.id) this.summary.id = select.id;
    this.summary.setAttribute("aria-expanded", "false");
    this.summary.setAttribute("aria-controls", `${this.uid}-panel`);
    const summaryText = doc.createElement("span");
    summaryText.className = "week-picker-summary-text";
    summaryText.id = `${this.uid}-summary`;
    this.summary.append(summaryText);
    const change = doc.createElement("span");
    change.className = "week-picker-change";
    change.setAttribute("aria-hidden", "true");
    this.summary.append(change);
    this.summary.setAttribute(
      "aria-labelledby",
      [labelEl?.id, summaryText.id].filter(Boolean).join(" ")
    );

    this.panel = doc.createElement("div");
    this.panel.className = "week-picker-panel";
    this.panel.id = `${this.uid}-panel`;
    this.panel.hidden = true;

    const header = doc.createElement("div");
    header.className = "week-picker-header";
    this.prevButton = this.navButton(doc, "‹", "Previous month", -1);
    this.nextButton = this.navButton(doc, "›", "Next month", 1);
    this.title = doc.createElement("div");
    this.title.className = "week-picker-title";
    this.title.id = `${this.uid}-title`;
    this.title.setAttribute("aria-live", "polite");
    header.append(this.prevButton, this.title, this.nextButton);

    const weekdays = doc.createElement("div");
    weekdays.className = "week-picker-row week-picker-weekdays";
    weekdays.setAttribute("aria-hidden", "true");
    weekdays.append(doc.createElement("span"));
    for (const day of WEEKDAYS) {
      const cell = doc.createElement("span");
      cell.textContent = day;
      weekdays.append(cell);
    }
    weekdays.append(doc.createElement("span"));

    this.list = doc.createElement("div");
    this.list.className = "week-picker-list";
    this.list.setAttribute("role", "listbox");
    this.list.tabIndex = 0;
    this.list.setAttribute("aria-labelledby", this.title.id);
    this.list.addEventListener("keydown", (e) => this.onKeyDown(e));
    this.list.addEventListener("click", (e) => this.onClick(e));

    const hint = doc.createElement("p");
    hint.className = "week-picker-hint";
    hint.textContent = "Tap a week to pick it.";

    this.panel.append(header, weekdays, this.list, hint);
    this.root.append(this.input, this.summary, this.panel);

    this.summary.addEventListener("click", () =>
      this.panel.hidden ? this.open() : this.close(false)
    );
    this.typeSource?.addEventListener("change", () => this.onTypeChange());

    select.replaceWith(this.root);
    this.syncValue(false);
    this.render();
    if (select.dataset.open === "true") this.open(false);
  }

  /** Why a week can't be picked, or null if it can. */
  reasonFor(sunday: string): string | null {
    const week = this.bySunday.get(sunday);
    if (!week) {
      return this.thisWeek && sunday < this.thisWeek
        ? "In the past"
        : "Not available";
    }
    if (this.typeSource) {
      const type = this.typeSource.value;
      return week.taken.includes(type)
        ? `Has a ${this.typeNames[type] ?? type} menu`
        : null;
    }
    return week.disabled ? (week.reason ?? "Not available") : null;
  }

  open(focus = true): void {
    this.panel.hidden = false;
    this.summary.setAttribute("aria-expanded", "true");
    this.root.classList.add("is-open");
    if (this.selected) this.active = this.selected;
    this.viewMonth = weekMonth(this.active);
    this.render();
    if (focus) this.list.focus();
  }

  close(focusSummary = true): void {
    this.panel.hidden = true;
    this.summary.setAttribute("aria-expanded", "false");
    this.root.classList.remove("is-open");
    if (focusSummary) this.summary.focus();
  }

  /** Pick a week by its Sunday. Returns false if it can't be picked. */
  select(sunday: string): boolean {
    if (this.reasonFor(sunday)) return false;
    this.selected = sunday;
    this.active = sunday;
    this.syncValue(true);
    this.render();
    return true;
  }

  showMonth(key: MonthKey): void {
    this.viewMonth = Math.min(this.maxMonth, Math.max(this.minMonth, key));
    const rows = monthRows(this.viewMonth);
    if (!rows.includes(this.active)) {
      this.active =
        (this.selected && rows.includes(this.selected)
          ? this.selected
          : rows.find((s) => !this.reasonFor(s))) ?? rows[0];
    }
    this.render();
  }

  private navButton(
    doc: Document,
    text: string,
    label: string,
    step: number
  ): HTMLButtonElement {
    const button = doc.createElement("button");
    button.type = "button";
    button.className = "week-picker-nav";
    button.textContent = text;
    button.setAttribute("aria-label", label);
    button.addEventListener("click", () =>
      this.showMonth(this.viewMonth + step)
    );
    return button;
  }

  private moveActive(sunday: string): void {
    const first = monthRows(this.minMonth)[0];
    const lastRows = monthRows(this.maxMonth);
    const last = lastRows[lastRows.length - 1];
    this.active = sunday < first ? first : sunday > last ? last : sunday;
    if (!monthRows(this.viewMonth).includes(this.active)) {
      this.viewMonth = Math.min(
        this.maxMonth,
        Math.max(this.minMonth, weekMonth(this.active))
      );
    }
    this.render();
  }

  private onKeyDown(e: KeyboardEvent): void {
    const rows = monthRows(this.viewMonth);
    switch (e.key) {
      case "ArrowDown":
      case "ArrowRight":
        this.moveActive(addDays(this.active, 7));
        break;
      case "ArrowUp":
      case "ArrowLeft":
        this.moveActive(addDays(this.active, -7));
        break;
      case "PageDown":
        this.moveActive(shiftMonths(this.active, 1));
        break;
      case "PageUp":
        this.moveActive(shiftMonths(this.active, -1));
        break;
      case "Home":
        this.moveActive(rows[0]);
        break;
      case "End":
        this.moveActive(rows[rows.length - 1]);
        break;
      case "Enter":
      case " ":
        if (this.select(this.active)) this.close();
        break;
      case "Escape":
        this.close();
        break;
      default:
        return;
    }
    e.preventDefault();
  }

  private onClick(e: MouseEvent): void {
    const row = (e.target as Element).closest<HTMLElement>("[data-sunday]");
    if (!row) return;
    const sunday = row.dataset.sunday as string;
    this.active = sunday;
    if (this.select(sunday)) this.close();
    else this.render();
  }

  private onTypeChange(): void {
    if (this.selected && this.reasonFor(this.selected)) {
      const free = this.weeks.find((w) => !this.reasonFor(w.sunday));
      this.selected = free?.sunday ?? null;
      if (free) this.active = free.sunday;
      this.syncValue(true);
    }
    this.render();
  }

  private syncValue(notify: boolean): void {
    const week = this.selected ? this.bySunday.get(this.selected) : undefined;
    this.input.value = week?.id ?? "";
    const text = this.summary.querySelector(".week-picker-summary-text")!;
    text.textContent = "";
    const doc = this.root.ownerDocument;
    if (week) {
      const main = doc.createElement("span");
      main.className = "week-picker-summary-range";
      main.textContent = `Week of ${rangeLabel(week.sunday)}`;
      const meta = doc.createElement("span");
      meta.className = "week-picker-summary-id";
      meta.textContent =
        week.sunday === this.thisWeek ? `This week · ${week.id}` : week.id;
      text.append(main, " ", meta);
    } else {
      text.textContent = "Pick a week";
    }
    const change = this.summary.querySelector(".week-picker-change")!;
    change.textContent = week ? "Change" : "Pick";
    if (notify) {
      const EventCtor = doc.defaultView?.Event ?? Event;
      this.input.dispatchEvent(new EventCtor("change", { bubbles: true }));
    }
  }

  render(): void {
    const doc = this.root.ownerDocument;
    this.title.textContent = monthTitle(this.viewMonth);
    this.prevButton.disabled = this.viewMonth <= this.minMonth;
    this.nextButton.disabled = this.viewMonth >= this.maxMonth;

    const rows = monthRows(this.viewMonth);
    this.list.textContent = "";
    for (const sunday of rows) {
      const week = this.bySunday.get(sunday);
      const reason = this.reasonFor(sunday);
      const isThisWeek = sunday === this.thisWeek;
      const isSelected = sunday === this.selected;
      const row = doc.createElement("div");
      row.id = `${this.uid}-${sunday}`;
      row.dataset.sunday = sunday;
      row.setAttribute("role", "option");
      row.setAttribute("aria-selected", String(isSelected));
      const classes = ["week-picker-row", "week-picker-week"];
      if (isSelected) classes.push("is-selected");
      if (sunday === this.active) classes.push("is-active");
      if (isThisWeek) classes.push("is-this-week");
      if (reason) {
        row.setAttribute("aria-disabled", "true");
        row.title = reason;
        classes.push("is-disabled");
        if (week) classes.push("is-taken");
        else if (this.thisWeek && sunday < this.thisWeek)
          classes.push("is-past");
      }
      row.className = classes.join(" ");

      const parts = [`Week of ${rangeLabel(sunday)}`];
      if (week) parts.push(week.id);
      if (isThisWeek) parts.push("this week");
      if (week?.note) parts.push(week.note);
      if (reason) parts.push(`unavailable: ${reason}`);
      row.setAttribute("aria-label", parts.join(", "));

      // The week's id ("26w50") in the left margin, so the row connects to
      // the name used elsewhere. CSS shows it on hover and for the selected
      // week; the aria-label above already says it.
      const idLabel = doc.createElement("span");
      idLabel.className = "week-picker-id";
      idLabel.setAttribute("aria-hidden", "true");
      if (week) {
        row.dataset.weekId = week.id;
        idLabel.textContent = week.id;
      }
      row.append(idLabel);

      for (let i = 0; i < 7; i++) {
        const date = addDays(sunday, i);
        const cell = doc.createElement("span");
        cell.className = "week-picker-day";
        if (monthKey(date) !== this.viewMonth) cell.classList.add("is-outside");
        cell.textContent = String(parseDate(date).getUTCDate());
        row.append(cell);
      }
      const tag = doc.createElement("span");
      tag.className = "week-picker-tag";
      if (isThisWeek) {
        const stamp = doc.createElement("span");
        stamp.className = "week-picker-stamp";
        stamp.textContent = "This week";
        tag.append(stamp);
      }
      const note = week?.note ?? (reason && week ? reason : null);
      if (note) {
        const noteEl = doc.createElement("span");
        noteEl.className = "week-picker-note";
        noteEl.textContent = note;
        tag.append(noteEl);
      }
      row.append(tag);
      this.list.append(row);
    }
    this.list.setAttribute(
      "aria-activedescendant",
      `${this.uid}-${this.active}`
    );
  }
}

/** Enhance every <select data-week-picker> under root. */
export function enhanceAll(root: ParentNode = document): WeekPicker[] {
  return Array.from(
    root.querySelectorAll<HTMLSelectElement>("select[data-week-picker]")
  ).map((select) => new WeekPicker(select));
}
