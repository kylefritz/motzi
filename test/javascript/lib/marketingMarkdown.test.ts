import { expect, test } from "bun:test";
import {
  htmlToMarkdown,
  normalizeLink,
  type CopyKind,
} from "../../../app/javascript/lib/marketingMarkdown";

function md(html: string, kind: CopyKind): string {
  const root = document.createElement("div");
  root.innerHTML = html;
  return htmlToMarkdown(root, kind);
}

test("a heading is one line of plain words", () => {
  expect(md("Community   Bakery", "line")).toBe("Community Bakery");
  expect(md("Closed<br>Dec 24", "line")).toBe("Closed Dec 24");
});

test("bold, italic and links come back as markdown", () => {
  expect(
    md('Pre-order <a href="/menu">Here</a> + Walk-ins Welcome', "line")
  ).toBe("Pre-order [Here](/menu) + Walk-ins Welcome");
  expect(
    md(
      "<p>Our storefront at <strong>2801 Guilford Ave</strong></p>",
      "markdown"
    )
  ).toBe("Our storefront at **2801 Guilford Ave**");
  expect(md("<p>a <b>bold </b>word and <i>this</i></p>", "markdown")).toBe(
    "a **bold** word and *this*"
  );
  expect(
    md(
      '<p><a href="https://www.thewinesource.com" target="_blank"><strong>The Wine Source</strong></a></p>',
      "markdown"
    )
  ).toBe("[**The Wine Source**](https://www.thewinesource.com)");
});

test("paragraphs and lists", () => {
  const html = `
    <p>We source from:</p>
    <ul><li>Migrash Farm</li><li>Next Step <strong>Produce</strong></li></ul>
    <p>See you soon.</p>`;
  expect(md(html, "markdown")).toBe(
    "We source from:\n\n- Migrash Farm\n- Next Step **Produce**\n\nSee you soon."
  );
});

test("what a browser leaves behind while typing: divs, loose text, spans, nbsp", () => {
  expect(
    md("First line<div>Second&nbsp;line</div><div><br></div>", "markdown")
  ).toBe("First line\n\nSecond line");
  expect(
    md('<p><span style="color: red">Pasted</span> words</p>', "markdown")
  ).toBe("Pasted words");
  expect(md("<div><p>One</p><p>Two</p></div>", "markdown")).toBe("One\n\nTwo");
});

test("a line break inside a paragraph stays a line break", () => {
  expect(md("<p>Thursday<br>Friday</p>", "markdown")).toBe("Thursday\nFriday");
});

test("typed characters that markdown would read as formatting are escaped", () => {
  expect(md("<p>2 * 3 [maybe] snake_case</p>", "markdown")).toBe(
    "2 \\* 3 \\[maybe\\] snake\\_case"
  );
  expect(md("<p>- not a list</p>", "markdown")).toBe("\\- not a list");
});

test("lines: one per line, from <br>s or from separate elements", () => {
  expect(md("2801 Guilford Ave<br>Baltimore, MD 21218", "lines")).toBe(
    "2801 Guilford Ave\nBaltimore, MD 21218"
  );
  expect(
    md(
      '<p class="hero-line">Locally Grown Grains</p><p class="hero-line">Freshly Milled Flour</p>',
      "lines"
    )
  ).toBe("Locally Grown Grains\nFreshly Milled Flour");
});

test("an emptied block is empty", () => {
  expect(md("<p><br></p>", "markdown")).toBe("");
  expect(md("  ", "line")).toBe("");
});

test("normalizeLink takes pages, web addresses, emails and phones", () => {
  expect(normalizeLink(" /menu ")).toBe("/menu");
  expect(normalizeLink("https://example.com/a")).toBe("https://example.com/a");
  expect(normalizeLink("example.com")).toBe("https://example.com");
  expect(normalizeLink("hello@example.com")).toBe("mailto:hello@example.com");
  expect(normalizeLink("tel:+14435550100")).toBe("tel:+14435550100");
  expect(normalizeLink("javascript:alert(1)")).toBeNull();
  expect(normalizeLink("//evil.example")).toBeNull();
  expect(normalizeLink("")).toBeNull();
});
