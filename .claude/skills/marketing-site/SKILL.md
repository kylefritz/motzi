---
name: marketing-site
description: How the editable marketing pages on motzibread.com work - MarketingCopy blocks and copy(:key), Admin → Marketing Site, the on-page editor (#544), MarketingPage sections, locked sections, history and Put back, and the UTF-8 rule. Use before changing the home, about/process, how it works, contact or added pages, the banner, the page editor (marketing_editor.ts), MarketingCopy, MarketingPage, MarketingPagesController or PagesController, or adding an editable block or section type.
---

# Marketing site: words and the page editor

## Words (#541)

The words on the marketing pages (the banner on every page, Home, Our Process, How It Works, Contact
Us) are editable in **Admin → Marketing Site** (`app/admin/marketing_site.rb`). Each block and its
original text live in `MarketingCopy` (`app/models/marketing_copy.rb`); the views call `copy(:key)`.
Edits are stored in `Setting.marketing_copy` (versioned like every Setting) and show right away. To
add an editable block, add it to `MarketingCopy::BLOCKS` and use `copy(:key)` in the view.

Markdown is rendered with raw HTML escaped. Links: only `/path` (not `//host`), `#anchor`,
`http(s)://`, `mailto:` and `tel:` become links; anything else (`javascript:`, `data:`) shows its
words as plain text. Links leaving the site open in a new tab.

## The page editor (#544)

Admins edit the marketing pages on the page itself: **Edit page** (bottom left, admins only) makes the
words editable where they are and puts Move up / Move down / Remove on each section and "Add a
section here" between them. Admin → Marketing Site adds and hides pages, lists every save with
**Put back**, and still has the word boxes above.

- **`MarketingPage`** (`marketing_pages`): a page is a list of sections (`sections` jsonb): `builtin`
  (a piece of one of the four original pages, a partial in `app/views/marketing_sections/builtin/`),
  `hero`, `text`, `photo`, `button`. The built-in pages have no row until someone changes their
  layout or hides them, so an untouched page renders exactly as the code has it. Added pages are
  served by `PagesController` from a last, constrained `/:slug` route. A new page is on the site as
  soon as it's added; **Hide** makes it a 404 for everyone but admins.
- **Words** of the original blocks stay in `Setting.marketing_copy` (`MarketingCopy`); the words of
  added sections are in the page row. Both are markdown. For admins `copy(:key)` wraps a block in an
  element with `data-copy-key`/`data-copy-kind`; visitors get the same HTML as before.
- **Empty means blank**: an emptied block is stored as `""` and shows nothing on the site. Only text
  equal to the original is dropped from storage. **Put back the original** (a button under each
  edited box in admin; **Original** in the editor's bar) is how the first words come back
  (`MarketingCopy.reset!`).
- **Locked**: the contact form (`MarketingPage::LOCKED_SECTIONS`) can be moved within its page but not
  removed: the editor shows no Remove on it, and `layout=` puts it back if a save leaves it out. The
  banner is in the layout, not a section, so it can't be removed or moved either; its words can be
  edited. An emptied banner line isn't rendered, and with both lines empty the whole
  `.marketing-announcement` strip is gone (admins still get the pieces with `ms-blank`, shown only
  while editing, so words can go back in).
- **Editor**: `app/javascript/entrypoints/marketing_editor.ts` (plain DOM, contenteditable, no editor
  library), `lib/marketingMarkdown.ts` turns what was typed back into markdown, saves go to
  `MarketingPagesController` (CSRF-checked; the editor sends `X-CSRF-Token`). Photos are Active
  Storage attachments on the page (`photos`).
- **History**: PaperTrail versions of `MarketingPage` rows and of the `marketing_copy` setting, one
  row per piece saved; `MarketingHistory` lists them and puts one back.
- **Always UTF-8**: everything stored here goes through `MarketingCopy.utf8` (force UTF-8, scrub): a
  binary string written from a `rails runner` once 500'd every marketing page. Do the same for any
  new text you store for these pages.

## Contact form

`/contact` emails the bakery via `ContactMailer`. Submissions are stored in `contact_messages` and
triaged at `/admin/contact_messages`. `CONTACT_INBOX` on Railway's `web` sets the destination
(default `info@motzibread.com`). Spam controls: a honeypot field and a rack-attack throttle (5/hour
per IP on POST /contact).
