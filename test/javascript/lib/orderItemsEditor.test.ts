import { beforeEach, expect, test } from "bun:test";
import {
  markChangedRows,
  setupOrderItemsEditor,
} from "../../../app/javascript/lib/orderItemsEditor";

beforeEach(() => {
  document.body.innerHTML = `
    <form data-order-items-editor>
      <table><tbody>
        <tr data-order-item="1" id="rye">
          <td><input type="number" name="items[1][quantity]" value="1" data-original="1"></td>
          <td><select name="items[1][pickup_day_id]" data-original="10">
            <option value="10" selected>Thursday</option>
            <option value="11">Saturday</option>
          </select></td>
          <td><input type="checkbox" name="items[1][remove]" value="1" data-original=""></td>
        </tr>
        <tr data-order-item="2" id="classic">
          <td><span>1</span></td>
          <td><select name="items[2][pickup_day_id]" data-original="10">
            <option value="10" selected>Thursday</option>
            <option value="11">Saturday</option>
          </select></td>
        </tr>
      </tbody></table>
      <span class="am-oi-summary"></span>
    </form>`;
});

const form = () => document.querySelector("form") as HTMLFormElement;
const row = (id: string) => document.getElementById(id)!;
const summary = () => document.querySelector(".am-oi-summary")!.textContent;

test("nothing is marked until something changes", () => {
  expect(markChangedRows(form())).toBe(0);
  expect(row("rye").classList.contains("am-oi-is-changed")).toBe(false);
  expect(summary()).toBe("");
});

test("a new day marks only that row", () => {
  const select = row("classic").querySelector("select")!;
  select.value = "11";
  expect(markChangedRows(form())).toBe(1);
  expect(row("classic").classList.contains("am-oi-is-changed")).toBe(true);
  expect(row("rye").classList.contains("am-oi-is-changed")).toBe(false);
  expect(summary()).toBe("1 line changed, not saved yet");

  select.value = "10";
  expect(markChangedRows(form())).toBe(0);
});

test("quantity and remove count as changes, and remove is marked", () => {
  row("rye").querySelector<HTMLInputElement>('input[type="number"]')!.value =
    "3";
  const remove = row("rye").querySelector<HTMLInputElement>(
    'input[type="checkbox"]'
  )!;
  remove.checked = true;
  row("classic").querySelector("select")!.value = "11";

  expect(markChangedRows(form())).toBe(2);
  expect(row("rye").classList.contains("am-oi-is-removed")).toBe(true);
  expect(summary()).toBe("2 lines changed, not saved yet");
});

test("setup listens for changes on the form", () => {
  setupOrderItemsEditor(document);
  const select = row("classic").querySelector("select")!;
  select.value = "11";
  select.dispatchEvent(new window.Event("change", { bubbles: true }));
  expect(row("classic").classList.contains("am-oi-is-changed")).toBe(true);
});
