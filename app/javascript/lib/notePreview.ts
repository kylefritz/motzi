// Write / Preview tabs for a markdown note, like GitHub's comment box. Used
// by the pizza kitchen's "Note for customers". The page renders:
//
//   <div data-note-editor>
//     <div role="tablist" hidden>
//       <button role="tab" data-note-tab="write">Write</button>
//       <button role="tab" data-note-tab="preview">Preview</button>
//     </div>
//     <div data-note-write> <textarea>…</textarea> </div>
//     <div data-note-preview hidden></div>
//   </div>
//
// Without this script the tabs stay hidden and the textarea works as before.
// Preview renders with bakersNoteHtml, the renderer members see.
import { bakersNoteHtml } from "./bakersNoteHtml";

export const EMPTY_PREVIEW = "Nothing to preview yet.";

export function setUpNoteEditor(root: HTMLElement): void {
  const tablist = root.querySelector<HTMLElement>('[role="tablist"]');
  const writeTab = root.querySelector<HTMLButtonElement>(
    '[data-note-tab="write"]'
  );
  const previewTab = root.querySelector<HTMLButtonElement>(
    '[data-note-tab="preview"]'
  );
  const writePanel = root.querySelector<HTMLElement>("[data-note-write]");
  const previewPanel = root.querySelector<HTMLElement>("[data-note-preview]");
  const textarea = writePanel?.querySelector("textarea");
  if (
    !tablist ||
    !writeTab ||
    !previewTab ||
    !writePanel ||
    !previewPanel ||
    !textarea
  ) {
    return;
  }

  const show = (preview: boolean, focus = true) => {
    if (preview) {
      const text = textarea.value.trim();
      previewPanel.innerHTML = text
        ? bakersNoteHtml(text)
        : `<p class="pk-soft">${EMPTY_PREVIEW}</p>`;
    }
    writePanel.hidden = preview;
    previewPanel.hidden = !preview;
    writeTab.setAttribute("aria-selected", String(!preview));
    previewTab.setAttribute("aria-selected", String(preview));
    writeTab.tabIndex = preview ? -1 : 0;
    previewTab.tabIndex = preview ? 0 : -1;
    if (!preview && focus) textarea.focus();
  };

  writeTab.addEventListener("click", () => show(false));
  previewTab.addEventListener("click", () => show(true));
  // arrow keys move between the two tabs, as a tablist should
  tablist.addEventListener("keydown", (e) => {
    if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
    e.preventDefault();
    const toPreview = writeTab.getAttribute("aria-selected") === "true";
    show(toPreview);
    (toPreview ? previewTab : writeTab).focus();
  });

  tablist.hidden = false;
  // the page opens on Write without moving focus
  show(false, false);
}

export function setUpNoteEditors(doc: Document = document): void {
  doc
    .querySelectorAll<HTMLElement>("[data-note-editor]")
    .forEach(setUpNoteEditor);
}
