// Pure helpers for the admin responsive shell (entrypoints/admin_mobile.ts).
// The CSS that reads these classes is app/assets/stylesheets/admin/_mobile.scss.

// Tables that keep their own layout: React islands, charts, the activity
// feed and anything opted out. (A show page's attribute table is stacked in
// CSS; see skipTable.)
export const SKIP_TABLES =
  "#react-builder, .dash-chart, [data-no-cards], body.admin_activity_feed, .traffic-table";

export function skipTable(table: HTMLTableElement): boolean {
  return (
    !!table.closest(SKIP_TABLES) ||
    !!table.parentElement?.matches(".attributes_table")
  );
}

// Up to three columns still fit a phone as an ordinary table.
export const MAX_PLAIN_COLUMNS = 3;

const text = (el: Element | null | undefined): string =>
  (el?.textContent || "").replace(/\s+/g, " ").trim();

export function headerLabels(table: HTMLTableElement): string[] {
  const row = table.tHead?.rows[0];
  return row ? Array.from(row.children).map((th) => text(th)) : [];
}

export function wantsCards(table: HTMLTableElement): boolean {
  return headerLabels(table).length > MAX_PLAIN_COLUMNS;
}

// Stamps data-label on each cell so CSS can show "LABEL value" rows when the
// header is hidden, and marks empty cells and the card's title cell.
// Returns true when the table became cards. Safe to call twice.
export function stampTable(table: HTMLTableElement): boolean {
  if (
    table.classList.contains("am-cards") ||
    table.classList.contains("am-plain")
  ) {
    return table.classList.contains("am-cards");
  }
  if (!wantsCards(table)) {
    table.classList.add("am-plain");
    return false;
  }
  const labels = headerLabels(table);
  // table.tBodies, not a selector: a table nested in a cell keeps its own rows
  const rows = Array.from(table.tBodies).flatMap((body) =>
    Array.from(body.rows)
  );
  rows.forEach((tr) => {
    // The first cell after the checkbox and id is the card's title (if it has
    // something to say; otherwise every cell keeps its label).
    let first = true;
    Array.from(tr.children).forEach((td, i) => {
      if (!(td instanceof HTMLElement) || td.tagName !== "TD") return;
      td.dataset.label = labels[i] || "";
      const empty =
        text(td) === "" && !td.querySelector("img, input, select, button, svg");
      td.classList.toggle("am-empty", empty);
      if (td.matches(".col-selectable, .col-id, .col-actions")) return;
      if (first && !empty) td.classList.add("am-title");
      first = false;
    });
  });
  table.classList.add("am-cards");
  return true;
}

export function stampTables(root: ParentNode): number {
  let cards = 0;
  root
    .querySelectorAll<HTMLTableElement>(
      "table.index_table, table.index_table table, .panel_contents table, .tab-content table"
    )
    .forEach((table) => {
      if (skipTable(table)) return;
      if (stampTable(table)) cards += 1;
    });
  return cards;
}

// True when the index is filtered (ransack's q[...] params are in the URL).
export function filtersActive(search: string): boolean {
  return /[?&]q(\[|%5B)/i.test(search);
}

export function isDeleteLink(link: Element): boolean {
  return (
    link.getAttribute("data-method") === "delete" ||
    /^delete\b/i.test(text(link))
  );
}
