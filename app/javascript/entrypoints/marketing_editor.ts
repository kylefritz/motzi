// The on-page editor for the marketing site (#544). Admins only: the layout
// loads this from marketing_pages/_editor.html.erb, which also holds the
// page's save and upload URLs and a <template> per section that can be added.
//
// "Edit page" makes the page's words editable where they are (every element
// with data-copy-kind), and puts Move up / Move down / Remove on each section
// and "Add a section here" between them. Save sends the words that changed
// and the order of the sections to MarketingPagesController and reloads, so
// what shows afterwards is what the server rendered. Cancel reloads.
//
// Plain DOM, no dependencies. Bold, Link and List use document.execCommand,
// which every browser still ships for contenteditable; what was typed is read
// back as markdown by lib/marketingMarkdown.ts.
import "../styles/marketing_editor.css";
import { csrfToken } from "../lib/csrf";
import {
  htmlToMarkdown,
  normalizeLink,
  type CopyKind,
} from "../lib/marketingMarkdown";

type Config = {
  slug: string;
  title: string;
  saveUrl: string;
  photoUrl: string;
  adminUrl: string;
};

const SECTION = "[data-section-id]";
const ADDABLE: [string, string][] = [
  ["text", "Heading + text"],
  ["photo", "Text + photo"],
  ["button", "Button"],
];

function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className: string,
  text?: string
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  node.className = className;
  if (text) node.textContent = text;
  if (node instanceof HTMLButtonElement) node.type = "button";
  return node;
}

function start(config: Config) {
  let editing = false;
  let changed = false;
  let active: HTMLElement | null = null;
  const dirty = new Set<HTMLElement>();
  // edited blocks to put back to their original words on Save
  const reset = new Set<string>();

  const launch = el("button", "me-launch", "Edit page");
  const bar = el("div", "me-bar");
  bar.hidden = true;
  const status = el("span", "me-status", `Editing: ${config.title}`);
  const bold = el("button", "me-fmt", "Bold");
  const link = el("button", "me-fmt", "Link");
  const list = el("button", "me-fmt", "List");
  const original = el("button", "me-fmt me-original", "Original");
  original.title = "Put back the original words";
  original.hidden = true;
  const pages = el("a", "me-pages", "Pages & history");
  pages.href = config.adminUrl;
  const cancel = el("button", "me-cancel", "Cancel");
  const save = el("button", "me-save", "Save");
  const format = el("div", "me-format");
  format.append(bold, link, list, original);
  const actions = el("div", "me-actions");
  actions.append(pages, cancel, save);
  bar.append(status, format, actions);
  document.body.append(launch, bar);

  const say = (text: string) => {
    status.textContent = text;
  };
  const touch = () => {
    changed = true;
    save.disabled = false;
  };

  // --- words -------------------------------------------------------------

  function makeEditable(root: ParentNode) {
    root.querySelectorAll<HTMLElement>("[data-copy-kind]").forEach((node) => {
      if (node.isContentEditable) return;
      node.contentEditable = "true";
      node.spellcheck = true;
      node.addEventListener("input", () => {
        dirty.add(node);
        touch();
      });
      node.addEventListener("focus", () => {
        active = node;
        list.disabled = node.dataset.copyKind !== "markdown";
        original.hidden = !node.dataset.copyEdited;
      });
      node.addEventListener("keydown", (e) => {
        if (e.key === "Enter" && node.dataset.copyKind === "line")
          e.preventDefault();
      });
      // a paste brings another site's fonts and colors; keep only the words
      node.addEventListener("paste", (e) => {
        e.preventDefault();
        const text = e.clipboardData?.getData("text/plain") ?? "";
        document.execCommand(
          "insertText",
          false,
          node.dataset.copyKind === "line" ? text.replace(/\s+/g, " ") : text
        );
      });
    });
  }

  function command(name: string, value?: string) {
    active?.focus();
    document.execCommand(name, false, value);
    if (active) dirty.add(active);
    touch();
  }

  // the bar's buttons must not take the selection away from the words
  for (const b of [bold, link, list, original])
    b.addEventListener("mousedown", (e) => e.preventDefault());
  // An edited block (even an emptied one) goes back to its original words.
  // The server has them, so they show after Save.
  original.addEventListener("click", () => {
    const node = active;
    const key = node?.dataset.copyKey;
    if (!node || !key) return;
    if (
      !window.confirm(
        "Put back the original words here? They show after you save."
      )
    )
      return;
    reset.add(key);
    dirty.delete(node);
    node.contentEditable = "false";
    node.classList.add("me-reset");
    original.hidden = true;
    touch();
    say("The original words come back when you save.");
  });
  bold.addEventListener("click", () => command("bold"));
  list.addEventListener("click", () => command("insertUnorderedList"));
  link.addEventListener("click", () => {
    const selection = window.getSelection();
    if (!active || !selection || selection.rangeCount === 0) return;
    const range = selection.getRangeAt(0).cloneRange();
    const anchor = (selection.anchorNode?.parentElement ?? null)?.closest("a");
    if (range.collapsed && !anchor) {
      window.alert("Select the words to turn into a link first.");
      return;
    }
    const typed = window.prompt(
      "Where should it go? A page here (/menu), a web address, or an email. Leave empty to remove the link.",
      anchor?.getAttribute("href") ?? ""
    );
    if (typed === null) return;
    if (anchor && range.collapsed) range.selectNodeContents(anchor);
    selection.removeAllRanges();
    selection.addRange(range);
    if (!typed.trim()) return command("unlink");
    const url = normalizeLink(typed);
    if (!url)
      return window.alert(
        "That doesn't look like a link. Try /menu or https://example.com."
      );
    command("createLink", url);
  });

  // --- sections ----------------------------------------------------------

  const sections = () =>
    Array.from(document.querySelectorAll<HTMLElement>(SECTION));
  const fieldOf = (section: HTMLElement, name: string) =>
    section.querySelector<HTMLElement>(`[data-field="${name}"]`);

  function tool(
    label: string,
    onClick: (button: HTMLButtonElement) => void,
    extra = ""
  ) {
    const b = el("button", `me-tool ${extra}`.trim(), label);
    b.addEventListener("click", () => onClick(b));
    return b;
  }

  function move(section: HTMLElement, by: -1 | 1) {
    const all = sections();
    const other = all[all.indexOf(section) + by];
    if (!other) return;
    if (by < 0) other.before(section);
    else other.after(section);
    touch();
    rebuild();
    section.scrollIntoView({ block: "center", behavior: "smooth" });
  }

  async function choosePhoto(section: HTMLElement, button: HTMLButtonElement) {
    const input = document.createElement("input");
    input.type = "file";
    input.accept = "image/jpeg,image/png,image/webp,image/gif";
    input.addEventListener("change", async () => {
      const file = input.files?.[0];
      if (!file) return;
      const label = button.textContent;
      button.textContent = "Uploading…";
      button.disabled = true;
      try {
        const body = new FormData();
        body.append("photo", file);
        const r = await fetch(config.photoUrl, {
          method: "POST",
          headers: {
            "X-CSRF-Token": csrfToken() ?? "",
            Accept: "application/json",
          },
          body,
        });
        const data = await r.json().catch(() => ({}));
        if (!r.ok)
          throw new Error(data.error || "That photo didn't upload. Try again.");
        const figure = section.querySelector("figure");
        let img = figure?.querySelector("img");
        if (figure && !img) {
          img = document.createElement("img");
          figure.append(img);
        }
        if (img) img.src = data.url;
        section.dataset.image = data.image;
        const alt = window.prompt(
          "Describe the photo in a few words, for people who can't see it.",
          section.dataset.alt ?? ""
        );
        if (alt !== null) section.dataset.alt = alt.trim();
        if (img) img.alt = section.dataset.alt ?? "";
        touch();
      } catch (e) {
        window.alert(
          e instanceof Error
            ? e.message
            : "That photo didn't upload. Try again."
        );
      } finally {
        button.textContent = label;
        button.disabled = false;
      }
    });
    input.click();
  }

  function toolsFor(section: HTMLElement): HTMLElement {
    const row = el("div", "me-tools");
    const all = sections();
    const at = all.indexOf(section);
    const up = tool("Move up", () => move(section, -1));
    const down = tool("Move down", () => move(section, 1));
    up.disabled = at === 0;
    down.disabled = at === all.length - 1;
    row.append(up, down);
    if (section.dataset.sectionType === "photo") {
      row.append(
        tool(section.dataset.image ? "Change photo" : "Choose photo", (b) =>
          choosePhoto(section, b)
        ),
        tool("Swap sides", () => {
          const side = section.dataset.side === "left" ? "right" : "left";
          section.dataset.side = side;
          section.classList.toggle("ms-photo--left", side === "left");
          section.classList.toggle("ms-photo--right", side === "right");
          touch();
        })
      );
    }
    if (section.dataset.sectionType === "button") {
      row.append(
        tool("Change link", () => {
          const typed = window.prompt(
            "Where should the button go? A page here (/menu) or a web address.",
            section.dataset.url ?? "/"
          );
          if (typed === null) return;
          const url = normalizeLink(typed);
          if (!url)
            return window.alert(
              "That doesn't look like a link. Try /menu or https://example.com."
            );
          section.dataset.url = url;
          section.querySelector("a")?.setAttribute("href", url);
          touch();
        })
      );
    }
    // the contact form can be moved but not taken off the page
    if (section.dataset.sectionLocked) return row;
    row.append(
      tool(
        "Remove",
        () => {
          if (!window.confirm("Remove this section from the page?")) return;
          section.remove();
          touch();
          rebuild();
        },
        "me-tool--remove"
      )
    );
    return row;
  }

  function addSection(type: string, place: (node: Node) => void) {
    const template = document.getElementById(
      `me-tpl-${type}`
    ) as HTMLTemplateElement | null;
    const section = template?.content.firstElementChild?.cloneNode(true) as
      HTMLElement | undefined;
    if (!section) return;
    section.dataset.sectionId = `s${Math.random().toString(36).slice(2, 12)}`;
    place(section);
    makeEditable(section);
    // new words count as changed even if nobody retypes them
    section
      .querySelectorAll<HTMLElement>("[data-copy-kind]")
      .forEach((node) => dirty.add(node));
    touch();
    rebuild();
    const first = section.querySelector<HTMLElement>("[data-copy-kind]");
    if (first) {
      first.focus();
      window.getSelection()?.selectAllChildren(first);
    }
    section.scrollIntoView({ block: "center", behavior: "smooth" });
  }

  function adder(place: (node: Node) => void): HTMLElement {
    const row = el("div", "me-add");
    const open = tool("+ Add a section here", () => {
      row.replaceChildren(
        ...ADDABLE.map(([type, label]) =>
          tool(label, () => addSection(type, place))
        ),
        tool("Never mind", () => row.replaceChildren(open))
      );
    });
    row.append(open);
    return row;
  }

  // The buttons around every section, drawn again after anything moves
  function rebuild() {
    document
      .querySelectorAll(".me-tools, .me-add")
      .forEach((node) => node.remove());
    const all = sections();
    const root = document.querySelector<HTMLElement>("[data-sections-root]");
    if (!all.length) {
      if (root)
        root.append(
          adder((node) => root.querySelector(".me-add")?.before(node))
        );
      return;
    }
    all[0].before(adder((node) => all[0].before(node)));
    for (const section of all) {
      section.before(toolsFor(section));
      section.after(adder((node) => section.after(node)));
    }
  }

  function serialize(section: HTMLElement): Record<string, string | undefined> {
    const type = section.dataset.sectionType ?? "";
    const base = { id: section.dataset.sectionId, type };
    if (type === "builtin") return { ...base, key: section.dataset.sectionKey };
    const words = (name: string, kind: CopyKind) => {
      const node = fieldOf(section, name);
      return node ? htmlToMarkdown(node, kind) : "";
    };
    if (type === "button")
      return {
        ...base,
        label: words("label", "line"),
        url: section.dataset.url,
      };
    const text = {
      ...base,
      heading: words("heading", "line"),
      body: words("body", "markdown"),
    };
    if (type !== "photo") return text;
    return {
      ...text,
      image: section.dataset.image,
      alt: section.dataset.alt,
      side: section.dataset.side,
    };
  }

  // --- edit, save, cancel ------------------------------------------------

  function enter() {
    editing = true;
    launch.hidden = true;
    bar.hidden = false;
    save.disabled = true;
    document.body.classList.add("me-editing");
    document.execCommand("defaultParagraphSeparator", false, "p");
    makeEditable(document);
    rebuild();
  }

  // Back to the page as the server has it, with the editor off (a new page
  // opens with ?edit, which would turn it straight back on)
  function leave() {
    const url = new URL(window.location.href);
    if (!url.searchParams.has("edit")) return window.location.reload();
    url.searchParams.delete("edit");
    window.location.replace(url.toString());
  }

  launch.addEventListener("click", enter);
  cancel.addEventListener("click", () => {
    if (changed && !window.confirm("Throw away the changes you haven't saved?"))
      return;
    changed = false;
    leave();
  });

  save.addEventListener("click", async () => {
    const copy: Record<string, string> = {};
    dirty.forEach((node) => {
      const key = node.dataset.copyKey;
      if (key && node.isConnected && !reset.has(key))
        copy[key] = htmlToMarkdown(node, node.dataset.copyKind as CopyKind);
    });
    save.disabled = true;
    say("Saving…");
    try {
      const r = await fetch(config.saveUrl, {
        method: "PATCH",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken() ?? "",
        },
        body: JSON.stringify({
          copy,
          reset: Array.from(reset),
          sections: sections().map(serialize),
        }),
      });
      const data = await r.json().catch(() => ({}));
      if (!r.ok)
        throw new Error(
          data.error || `That didn't save (${r.status}). Try again.`
        );
      changed = false;
      leave();
    } catch (e) {
      console.error(e);
      say(e instanceof Error ? e.message : "That didn't save. Try again.");
      save.disabled = false;
    }
  });

  // While editing, a tap on a link or button on the page puts the cursor
  // there; it doesn't leave the page or send the contact form.
  document.addEventListener(
    "click",
    (e) => {
      if (!editing) return;
      const target = e.target as HTMLElement;
      if (bar.contains(target) || target.closest(".me-tools, .me-add, .fb"))
        return;
      if (target.closest("a, button, input[type=submit]")) e.preventDefault();
    },
    true
  );
  document.addEventListener(
    "submit",
    (e) => {
      if (editing) e.preventDefault();
    },
    true
  );
  window.addEventListener("beforeunload", (e) => {
    if (changed) e.preventDefault();
  });

  if (new URLSearchParams(window.location.search).has("edit")) enter();
}

function boot() {
  const node = document.getElementById("marketing-editor");
  if (!node) return;
  const d = node.dataset;
  start({
    slug: d.slug ?? "",
    title: d.title ?? "",
    saveUrl: d.saveUrl ?? "",
    photoUrl: d.photoUrl ?? "",
    adminUrl: d.adminUrl ?? "/admin/marketing_site",
  });
}

if (document.readyState === "loading")
  document.addEventListener("DOMContentLoaded", boot);
else boot();
