import { expect, test } from "bun:test";
import { bakersNoteHtml } from "../../../app/javascript/lib/bakersNoteHtml";

test("markdown formatting and ordinary links stay", () => {
  const html = bakersNoteHtml(
    "**Fresh** rye. See [the menu](https://motzibread.com/menu)."
  );
  expect(html).toContain("<strong>Fresh</strong>");
  expect(html).toContain('href="https://motzibread.com/menu"');
});

test("raw HTML from a chef can't run script", () => {
  const html = bakersNoteHtml(
    [
      "<img src=x onerror=alert(1)>",
      "<script>alert(2)</script>",
      "[click](javascript:alert(3))",
      '<a href="javascript:alert(4)">raw</a>',
    ].join("\n\n")
  );
  expect(html).not.toContain("onerror");
  expect(html).not.toContain("<script");
  expect(html).not.toContain("javascript:");
  // the harmless parts are still there
  expect(html).toContain("<img");
  expect(html).toContain("click");
  expect(html).toContain("raw");
});

test("an empty note is empty", () => {
  expect(bakersNoteHtml(null)).toBe("");
});
