// What an admin typed on a marketing page (contenteditable HTML), turned back
// into the small markdown the server stores and renders (MarketingCopy):
// **bold**, *italic*, [words](link), "- " lists, paragraphs. Anything else a
// browser or a paste leaves behind (spans, fonts, divs) is read as its text.
//
// Kinds match MarketingCopy's:
//   line      one line (a heading, the banner)
//   lines     short lines, one per line (taglines, an address)
//   markdown  paragraphs and lists
export type CopyKind = "line" | "lines" | "markdown";

const BLOCK_TAGS = new Set([
  "P",
  "DIV",
  "UL",
  "OL",
  "LI",
  "H1",
  "H2",
  "H3",
  "H4",
  "BLOCKQUOTE",
  "ADDRESS",
]);

// Characters markdown would read as formatting if someone typed them
function escapeText(text: string): string {
  return text.replace(/\u00a0/g, " ").replace(/([\\*_[\]`])/g, "\\$1");
}

// **bold** has to hug its words: " word " inside <strong> becomes " **word** "
function wrap(inner: string, mark: string): string {
  const m = inner.match(/^(\s*)([\s\S]*?)(\s*)$/);
  if (!m || !m[2]) return inner;
  return `${m[1]}${mark}${m[2]}${mark}${m[3]}`;
}

function inlineOf(node: Node): string {
  if (node.nodeType === Node.TEXT_NODE) {
    return escapeText(node.textContent ?? "").replace(/\s*\n\s*/g, " ");
  }
  if (node.nodeType !== Node.ELEMENT_NODE) return "";
  const el = node as HTMLElement;
  const inner = () => Array.from(el.childNodes).map(inlineOf).join("");
  switch (el.tagName) {
    case "BR":
      return "\n";
    case "STRONG":
    case "B":
      return wrap(inner(), "**");
    case "EM":
    case "I":
      return wrap(inner(), "*");
    case "A": {
      const href = (el.getAttribute("href") ?? "").trim();
      const words = inner().trim();
      if (!words) return "";
      return href
        ? `[${words}](${href.replace(/[\s)]/g, encodeURIComponent)})`
        : words;
    }
    case "SCRIPT":
    case "STYLE":
      return "";
    default:
      return inner();
  }
}

const tidy = (s: string) =>
  s
    .split("\n")
    .map((line) => line.replace(/[ \t]+/g, " ").trim())
    .join("\n")
    .replace(/^\n+|\n+$/g, "");

function isBlock(node: Node): node is HTMLElement {
  return (
    node.nodeType === Node.ELEMENT_NODE &&
    BLOCK_TAGS.has((node as HTMLElement).tagName)
  );
}

// A paragraph that starts like a list item or heading would turn into one
const escapeLead = (s: string) =>
  s.replace(/^(\s*)([-+#>]|\d+\.)(\s)/, "$1\\$2$3");

function blocksOf(root: Node, out: string[]): void {
  let run = "";
  const flush = () => {
    const text = tidy(run);
    if (text) out.push(escapeLead(text));
    run = "";
  };
  for (const child of Array.from(root.childNodes)) {
    if (!isBlock(child)) {
      run += inlineOf(child);
      continue;
    }
    flush();
    if (child.tagName === "UL" || child.tagName === "OL") {
      const items = Array.from(child.children)
        .filter((li) => li.tagName === "LI")
        .map((li) => tidy(inlineOf(li)).replace(/\n+/g, " "))
        .filter(Boolean)
        .map((text, i) =>
          child.tagName === "OL" ? `${i + 1}. ${text}` : `- ${text}`
        );
      if (items.length) out.push(items.join("\n"));
    } else if (Array.from(child.childNodes).some(isBlock)) {
      blocksOf(child, out); // a div the browser wrapped around paragraphs
    } else {
      const text = tidy(inlineOf(child));
      if (text) out.push(escapeLead(text));
    }
  }
  flush();
}

export function htmlToMarkdown(root: Node, kind: CopyKind): string {
  if (kind === "line") {
    return tidy(inlineOf(root)).replace(/\s*\n\s*/g, " ");
  }
  const blocks: string[] = [];
  blocksOf(root, blocks);
  if (kind === "lines") {
    return blocks
      .flatMap((b) => b.split("\n"))
      .map((line) => line.replace(/^\\([-+#>])/, "$1").trim())
      .filter(Boolean)
      .join("\n");
  }
  return blocks.join("\n\n");
}

// A link someone typed in the Link box: a page on this site (/menu), a web
// address, an email or a phone number. "example.com" gets https://.
export function normalizeLink(input: string): string | null {
  const url = input.trim();
  if (!url) return null;
  if (/^(\/(?!\/)|https?:\/\/|mailto:|tel:|#)/i.test(url)) return url;
  if (/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(url)) return `mailto:${url}`;
  if (/^[a-z0-9-]+(\.[a-z0-9-]+)+(\/\S*)?$/i.test(url)) return `https://${url}`;
  return null;
}
