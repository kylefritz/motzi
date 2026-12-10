import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  filtersActive,
  headerLabels,
  isDeleteLink,
  stampTable,
  stampTables,
  wantsCards,
} from "../../../app/javascript/lib/adminMobile";

// An ActiveAdmin index table, trimmed to what the script reads.
const INDEX = `
  <table class="index_table" id="index_table_users">
    <thead>
      <tr>
        <th class="col col-selectable"></th>
        <th class="col col-id"><a href="?order=id_desc">Id</a></th>
        <th class="col col-first_name"><a href="?order=first_name_desc">First  Name</a></th>
        <th class="col col-email">Email</th>
        <th class="col col-phone">Phone</th>
        <th class="col col-stats">Stats</th>
        <th class="col col-actions"></th>
      </tr>
    </thead>
    <tbody>
      <tr id="user_1">
        <td class="col col-selectable"><input type="checkbox" /></td>
        <td class="col col-id"><a href="/admin/users/1">1</a></td>
        <td class="col col-first_name"><span>Meg</span></td>
        <td class="col col-email">meg@example.com</td>
        <td class="col col-phone">  </td>
        <td class="col col-stats">
          <table class="sales">
            <thead><tr><th>Type</th><th>Qty</th></tr></thead>
            <tbody><tr><td>Credit Sales</td><td>3</td></tr></tbody>
          </table>
        </td>
        <td class="col col-actions"><a class="member_link" href="/admin/users/1">View</a></td>
      </tr>
      <tr id="user_2">
        <td class="col col-selectable"><input type="checkbox" /></td>
        <td class="col col-id"><a href="/admin/users/2">2</a></td>
        <td class="col col-first_name"><span></span></td>
        <td class="col col-email">rye@example.com</td>
        <td class="col col-phone">555-0100</td>
        <td class="col col-stats"></td>
        <td class="col col-actions"></td>
      </tr>
    </tbody>
  </table>`;

const SHORT = `
  <div class="panel"><div class="panel_contents">
    <table id="short">
      <thead><tr><th>Item</th><th>Qty</th></tr></thead>
      <tbody><tr><td>Classic</td><td>4</td></tr></tbody>
    </table>
  </div></div>`;

const table = (id: string) => document.getElementById(id) as HTMLTableElement;
const cell = (row: string, col: string) =>
  document.querySelector<HTMLElement>(`#${row} > td.col-${col}`)!;

// clean before and after: later test files share this document (CI runs the
// files in a different order than a Mac, and a leftover admin nav broke them)
const reset = () => {
  document.body.className = "";
  document.body.innerHTML = "";
};
beforeEach(reset);
afterEach(reset);

test("headerLabels reads the header text, whitespace collapsed", () => {
  document.body.innerHTML = INDEX;

  expect(headerLabels(table("index_table_users"))).toEqual([
    "",
    "Id",
    "First Name",
    "Email",
    "Phone",
    "Stats",
    "",
  ]);
});

test("a table with more than three columns becomes cards with data-labels", () => {
  document.body.innerHTML = INDEX;
  const users = table("index_table_users");

  expect(wantsCards(users)).toBe(true);
  expect(stampTable(users)).toBe(true);
  expect(users.classList.contains("am-cards")).toBe(true);
  expect(cell("user_1", "email").dataset.label).toBe("Email");
  expect(cell("user_1", "id").dataset.label).toBe("Id");
  expect(cell("user_1", "actions").dataset.label).toBe("");
});

test("three columns or fewer stay a plain table", () => {
  document.body.innerHTML = SHORT;
  const short = table("short");

  expect(wantsCards(short)).toBe(false);
  expect(stampTable(short)).toBe(false);
  expect(short.classList.contains("am-plain")).toBe(true);
  expect(short.classList.contains("am-cards")).toBe(false);
  expect(short.querySelector("td")!.dataset.label).toBeUndefined();
});

test("the first cell after the checkbox and id is the card title", () => {
  document.body.innerHTML = INDEX;
  stampTable(table("index_table_users"));

  expect(cell("user_1", "first_name").classList.contains("am-title")).toBe(
    true
  );
  expect(cell("user_1", "id").classList.contains("am-title")).toBe(false);
  expect(document.querySelectorAll("#user_1 > td.am-title").length).toBe(1);
});

test("an empty first cell leaves the card without a title rather than promoting another column", () => {
  document.body.innerHTML = INDEX;
  stampTable(table("index_table_users"));

  expect(document.querySelectorAll("#user_2 > td.am-title").length).toBe(0);
  expect(cell("user_2", "first_name").classList.contains("am-empty")).toBe(
    true
  );
});

test("blank cells are marked empty; a cell holding only a control is not", () => {
  document.body.innerHTML = INDEX;
  stampTable(table("index_table_users"));

  expect(cell("user_1", "phone").classList.contains("am-empty")).toBe(true);
  expect(cell("user_2", "stats").classList.contains("am-empty")).toBe(true);
  expect(cell("user_1", "selectable").classList.contains("am-empty")).toBe(
    false
  );
  expect(cell("user_2", "phone").classList.contains("am-empty")).toBe(false);
});

test("a table nested in a cell keeps its own rows and labels", () => {
  document.body.innerHTML = INDEX;
  stampTables(document);
  const nested = document.querySelector<HTMLTableElement>("table.sales")!;

  // the outer table's labels were not stamped onto the nested rows
  expect(nested.querySelector("td")!.dataset.label).toBeUndefined();
  expect(nested.classList.contains("am-plain")).toBe(true);
});

test("stampTables is idempotent and counts the card tables", () => {
  document.body.innerHTML = INDEX + SHORT;

  expect(stampTables(document)).toBe(1);
  const html = document.body.innerHTML;
  expect(stampTables(document)).toBe(1);
  expect(document.body.innerHTML).toBe(html);
});

test("stampTables leaves opted-out tables, React islands and attribute tables alone", () => {
  const wide = (id: string) => `
    <table id="${id}">
      <thead><tr><th>A</th><th>B</th><th>C</th><th>D</th></tr></thead>
      <tbody><tr><td>1</td><td>2</td><td>3</td><td>4</td></tr></tbody>
    </table>`;
  document.body.innerHTML = `
    <div class="panel_contents" data-no-cards>${wide("opted-out")}</div>
    <div class="panel_contents"><div id="react-builder">${wide("island")}</div></div>
    <div class="panel_contents"><div class="attributes_table">${wide("attrs")}</div></div>
    <div class="panel_contents"><div class="attributes_table"><table><tbody><tr><th>Sales</th>
      <td>${wide("inside-attrs")}</td></tr></tbody></table></div></div>
    <div class="panel_contents">${wide("normal")}</div>`;

  expect(stampTables(document)).toBe(2);
  for (const id of ["opted-out", "island", "attrs"]) {
    expect(table(id).className).toBe("");
  }
  expect(table("inside-attrs").classList.contains("am-cards")).toBe(true);
  expect(table("normal").classList.contains("am-cards")).toBe(true);
});

test("stampTables skips every table on the activity feed", () => {
  document.body.className = "admin_activity_feed";
  document.body.innerHTML = INDEX;

  expect(stampTables(document)).toBe(0);
  expect(table("index_table_users").className).toBe("index_table");
});

test("filtersActive spots ransack params, plain or percent-encoded", () => {
  expect(filtersActive("?q[email_cont]=meg&commit=Filter")).toBe(true);
  expect(filtersActive("?scope=all&q%5Bemail_cont%5D=meg")).toBe(true);
  expect(filtersActive("?scope=all&order=id_desc")).toBe(false);
  expect(filtersActive("?query=meg")).toBe(false);
  expect(filtersActive("")).toBe(false);
});

test("isDeleteLink matches by method or by label", () => {
  document.body.innerHTML = `
    <a id="a" data-method="delete" href="#">Remove</a>
    <a id="b" href="#"> Delete User </a>
    <a id="c" href="#">Edit User</a>
    <a id="d" href="#">Undelete</a>`;

  expect(isDeleteLink(document.getElementById("a")!)).toBe(true);
  expect(isDeleteLink(document.getElementById("b")!)).toBe(true);
  expect(isDeleteLink(document.getElementById("c")!)).toBe(false);
  expect(isDeleteLink(document.getElementById("d")!)).toBe(false);
});
