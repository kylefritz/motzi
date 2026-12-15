---
name: admin-styles
description: How Motzi's /admin (ActiveAdmin) is styled and made to work on a phone - the Sprockets entries and admin/ partials, --motzi-* design tokens, the 768px phone shell, tables as cards, the nav drawer, control sizes and button colors. Use before changing any admin page's look, adding an admin stylesheet or panel, a wide table, an admin React island's styling, or anything in app/assets/stylesheets/admin/, admin_pages.scss, admin_mobile.ts or adminNavDrawer.ts.
---

# Admin styles

`/admin` (ActiveAdmin) wears the Motzi Design System too (see "Design system" in CLAUDE.md), and
works on a phone.

- **Entries**: two Sprockets stylesheets go in every admin page's head.
  - `app/assets/stylesheets/active_admin.scss` imports `_shop`, then the partials in
    `app/assets/stylesheets/admin/`: `_tokens` (tokens), `_theme` (the look, all widths),
    `_mobile` (the phone shell, imported last) and one partial per page with its own styles
    (`_activity_feed`, `_spam`, `_cache`, `_dashboard`, `_misc`, `_marketing_site`), plus the shared
    `_week_picker`, `_user_picker` and `_whats_new`. A new page partial goes in that import list,
    before `admin/mobile`.
  - `app/assets/stylesheets/admin_pages.scss` is standalone (no shop or ActiveAdmin imports), loaded
    by `config/initializers/admin_pages_head.rb` with its script `app/javascript/entrypoints/admin_pages.ts`:
    the phone-first pages (dashboard quick bar and folds, member search, the user page's facts and
    Add credits, the pickup list). Every class starts `ap-`.
- **Tokens**: `admin/_tokens.scss` has the SCSS variables (`$purple`, `$ink-soft`, `$line`…) and
  publishes them as `--motzi-*` custom properties on `:root` (`--motzi-purple`, `-red`, `-cream`,
  `-ink`, `-ink-soft`, `-wheat`, `-line`, `-crust`, `-card`, `-tap`, `-radius`, `-radius-card`,
  `-font`, `-font-accent`). Other admin CSS (`admin_pages.scss`) and React islands read them with a
  fallback: `var(--motzi-purple, #352C63)`. Purple and red follow `$primary`/`$secondary` in
  `_shop.scss`.
- **One breakpoint: 768px.** At or below it (`$phone`), `_mobile.scss` makes the page one column: a
  slim sticky bar (site title, the current section's name, a "Menu" button that opens the tabs as a
  drawer), filters collapsed above the content, tables as cards, 16px text, 44px controls. It is
  `@media screen` only, so the printed pickup list keeps the desktop table.
- **Viewport meta + script** come from `config/initializers/active_admin_mobile.rb` (ActiveAdmin
  emits no viewport tag of its own). The script is `app/javascript/entrypoints/admin_mobile.ts`
  (helpers in `app/javascript/lib/adminMobile.ts`, tests in `test/javascript/lib/adminMobile.test.ts`).
  It only adds buttons, classes and labels: the top bar and its drawer
  (`app/javascript/lib/adminNavDrawer.ts`, tests beside the others: it wraps `#tabs` and
  `#utility_nav` in `nav.am-drawer`, which is `display: contents` on a desktop; Credits/Advanced
  become show/hide rows in the drawer and tap-to-open dropdowns on a wide touch screen; Escape, a tap
  on the page behind, or tabbing out closes it), a toggle on each sidebar section ("Filters · on"
  when the URL has `q[...]`), and `data-label="<column header>"` on the cells of index tables and
  tables in panels.
- **Tables as cards**: a table with more than three columns gets `am-cards` and each row becomes a
  card on a phone (first cell is the title, the rest read "LABEL value", empty cells are hidden).
  Three columns or fewer stay a table (`am-plain`). To keep a wide table as a table, put
  `data-no-cards` on it or a wrapper; it then scrolls sideways inside its panel. Tables inside
  `#react-builder` and on the activity feed are left alone.
- **Utility links** (top right on a desktop, the bottom of the drawer on a phone) are built in
  `config/initializers/active_admin.rb` (`build_menu :utility_navigation`): the signed-in admin,
  Logout. The pizza kitchen is a main tab, "🍕 Pizza", right after Orders (`build_menu :default`).
- **Control sizes**: with a mouse, buttons, inputs and selects are compact (30px tall, 13–14px text;
  `am-btn` in `_theme.scss`). 44px tap targets are for phones (`_mobile.scss`) and wide touch screens
  (the `(pointer: coarse)` block at the end of `_theme.scss`) only.
- **Red** is for errors and real deletes only: Cancel, Clear and secondary actions are white with a
  purple border; Delete is a quiet red outline, set apart from Edit.
- **CSRF**: admin writes check the token (see "Error tracking" in CLAUDE.md for what a hand-written
  form or React island needs).
