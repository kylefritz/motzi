import { afterEach, beforeEach, expect, test } from "bun:test";
import {
  EMPTY_PREVIEW,
  setUpNoteEditors,
} from "../../../app/javascript/lib/notePreview";
import { bakersNoteHtml } from "../../../app/javascript/lib/bakersNoteHtml";

// the markup in app/views/pizza/weeks/show.html.erb
beforeEach(() => {
  document.body.innerHTML = `
    <div data-note-editor>
      <div role="tablist" hidden>
        <button type="button" role="tab" data-note-tab="write" aria-selected="true">Write</button>
        <button type="button" role="tab" data-note-tab="preview" aria-selected="false" tabindex="-1">Preview</button>
      </div>
      <div data-note-write><textarea>Dough **fermented 3 days**.</textarea></div>
      <div data-note-preview hidden></div>
    </div>`;
});
afterEach(() => {
  document.body.innerHTML = "";
});

const $ = <T extends HTMLElement>(sel: string) =>
  document.querySelector(sel) as T;
const tablist = () => $('[role="tablist"]');
const writeTab = () => $<HTMLButtonElement>('[data-note-tab="write"]');
const previewTab = () => $<HTMLButtonElement>('[data-note-tab="preview"]');
const writePanel = () => $("[data-note-write]");
const previewPanel = () => $("[data-note-preview]");
const textarea = () => $<HTMLTextAreaElement>("textarea");

test("the tabs appear with the script, opening on Write", () => {
  setUpNoteEditors();
  expect(tablist().hidden).toBe(false);
  expect(writePanel().hidden).toBe(false);
  expect(previewPanel().hidden).toBe(true);
  expect(writeTab().getAttribute("aria-selected")).toBe("true");
  // opening the page doesn't move focus into the box
  expect(document.activeElement).not.toBe(textarea());
});

test("Preview renders the markdown the way the Pizza tab does", () => {
  setUpNoteEditors();
  previewTab().click();
  expect(writePanel().hidden).toBe(true);
  expect(previewPanel().hidden).toBe(false);
  expect(previewTab().getAttribute("aria-selected")).toBe("true");
  expect(writeTab().getAttribute("aria-selected")).toBe("false");
  expect(previewPanel().innerHTML).toBe(
    bakersNoteHtml("Dough **fermented 3 days**.")
  );
  expect(previewPanel().querySelector("strong")?.textContent).toBe(
    "fermented 3 days"
  );

  // what you type next shows on the next Preview; Write puts you back in the box
  writeTab().click();
  expect(writePanel().hidden).toBe(false);
  expect(document.activeElement).toBe(textarea());
  textarea().value = "Hot honey on *everything*";
  previewTab().click();
  expect(previewPanel().querySelector("em")?.textContent).toBe("everything");
});

test("an empty note says there's nothing to preview", () => {
  setUpNoteEditors();
  textarea().value = "   ";
  previewTab().click();
  expect(previewPanel().textContent).toBe(EMPTY_PREVIEW);
});

test("arrow keys move between the tabs", () => {
  setUpNoteEditors();
  tablist().dispatchEvent(
    new window.KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true })
  );
  expect(previewPanel().hidden).toBe(false);
  expect(document.activeElement).toBe(previewTab());
  tablist().dispatchEvent(
    new window.KeyboardEvent("keydown", { key: "ArrowLeft", bubbles: true })
  );
  expect(writePanel().hidden).toBe(false);
  expect(document.activeElement).toBe(writeTab());
});
