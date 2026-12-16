require "test_helper"
require "minitest/mock"

# The checks that keep What's New honest (config/whats_new.yml): a bad entry
# fails CI, not the page. Mirrors Corridor's.
class WhatsNewTest < ActiveSupport::TestCase
  # Where a data-whats-new tag can live: admin pages (Arbre .rb and ERB), the
  # kitchen's and the member site's views, the React islands, and the admin
  # menu (config/initializers/active_admin.rb).
  TAG_GLOBS = %w[app/**/*.{rb,erb,ts,tsx} config/initializers/active_admin.rb].freeze

  LINK = { href: "/admin/orders", highlight: "move-pickup-day" }.freeze

  ENTRIES = [
    { date: "2026-11-03", title: "For admins", body: "b", audience: "admins" },
    { date: "2026-11-02", title: "For chefs", body: "b", audience: "chefs" },
    { date: "2026-11-01", title: "For members", body: "b", audience: "members" }
  ].map { |attrs| WhatsNew::Entry.from(attrs.merge(LINK)) }.freeze

  def entry(**attrs)
    WhatsNew::Entry.from({ date: "2026-11-01", title: "t", body: "b", audience: "members" }.merge(LINK).merge(attrs))
  end

  def titles(role) = WhatsNew.visible_to(role: role, entries: ENTRIES).map(&:title)

  # Audience

  test "each role reads only its audiences" do
    assert_equal [ "For members" ], titles("member")
    assert_equal [ "For chefs", "For members" ], titles("chef")
    assert_equal [ "For admins", "For chefs", "For members" ], titles("admin")
  end

  test "an unknown role reads member entries only" do
    assert_equal [ "For members" ], titles(nil)
  end

  test "roles come from the user: staff, then pizza chef, then anyone signed in" do
    assert_equal "admin", WhatsNew.role_for(users(:kyle))
    assert_equal "chef", WhatsNew.role_for(User.new(pizza_chef: true))
    assert_equal "admin", WhatsNew.role_for(User.new(pizza_chef: true, is_admin: true))
    assert_equal "member", WhatsNew.role_for(users(:jess))
    assert_equal "member", WhatsNew.role_for(nil)
  end

  test "an unknown or missing audience is refused rather than shown to everyone" do
    assert_raises(ArgumentError) { entry(audience: "everyone") }
    assert_raises(ArgumentError) { entry(audience: nil) }
  end

  test "the latest date is the newest one this reader can see" do
    assert_equal "2026-11-01", WhatsNew.latest_date(role: "member", entries: ENTRIES)
    assert_equal "2026-11-02", WhatsNew.latest_date(role: "chef", entries: ENTRIES)
    assert_equal "2026-11-03", WhatsNew.latest_date(role: "admin", entries: ENTRIES)
  end

  # The dot

  test "the dot shows until the reader has seen their newest entry" do
    admin = users(:kyle)
    admin.whats_new_seen_at = nil
    assert WhatsNew.unseen?(admin, entries: ENTRIES), "never opened"

    admin.whats_new_seen_at = Time.zone.parse("2026-11-02 12:00")
    assert WhatsNew.unseen?(admin, entries: ENTRIES), "an admin entry is newer"

    admin.whats_new_seen_at = Time.zone.parse("2026-11-03 09:00")
    assert_not WhatsNew.unseen?(admin, entries: ENTRIES)
  end

  test "a chef's dot can't announce an admin-only entry" do
    chef = User.new(pizza_chef: true, whats_new_seen_at: Time.zone.parse("2026-11-02 12:00"))
    assert_not WhatsNew.unseen?(chef, entries: ENTRIES)
    assert_not WhatsNew.unseen?(nil, entries: ENTRIES)
  end

  # Links

  test "an entry needs a link and something to highlight" do
    assert_raises(ArgumentError) { entry(href: nil) }
    assert_raises(ArgumentError) { entry(highlight: " ") }
  end

  test "the link carries the highlight key, keeping any query and anchor" do
    assert_equal "/admin/orders?whats_new=move-pickup-day", entry.link
    assert_equal "/admin/orders?scope=all&whats_new=move-pickup-day", entry(href: "/admin/orders?scope=all").link
    assert_equal "/menu?whats_new=move-pickup-day#pizza", entry(href: "/menu#pizza").link
  end

  test "an example replaces the href and keeps the key" do
    assert_equal "/admin/orders/7?whats_new=move-pickup-day", entry.link("/admin/orders/7")
  end

  test "an unknown example kind is refused" do
    assert_raises(ArgumentError) { entry(example: "some_record") }
  end

  test "examples resolve to a real record, or nil so the href stands" do
    stock = entry(example: "stocked_item", href: "/admin/items")
    item = items(:classic)
    item.update_columns(stock: 6, stock_counted_from: Time.current)
    assert_equal "/admin/items/#{item.id}", WhatsNewExamples.new(users(:kyle)).href_for(stock)

    assert_nil WhatsNewExamples.new(users(:kyle)).href_for(entry)

    # a pickup list someone ordered for: the next one, else the latest
    list = entry(example: "pickup_list", href: "/admin")
    latest = PickupDay.unscoped.where(id: OrderItem.select(:pickup_day_id)).reorder(pickup_at: :desc).first
    assert_equal "/admin/pickup_days/#{latest.id}", WhatsNewExamples.new(users(:kyle)).href_for(list)
    soon = menus(:week1).pickup_days.create!(pickup_at: 3.days.from_now, order_deadline_at: 1.day.from_now)
    OrderItem.create!(order: orders(:kyle_week1), item: items(:classic), pickup_day: soon)
    menus(:week1).pickup_days.create!(pickup_at: 2.days.from_now, order_deadline_at: 1.day.from_now) # nobody ordered
    assert_equal "/admin/pickup_days/#{soon.id}", WhatsNewExamples.new(users(:kyle)).href_for(list)

    # a pickup list with a later day to move people to (#608): soon is
    # week1's last day, so the latest earlier day with a next day
    movable = entry(example: "movable_pickup_list", href: "/admin")
    href = WhatsNewExamples.new(users(:kyle)).href_for(movable)
    day = PickupDay.unscoped.find(href.split("/").last)
    assert PickupMove.next_day(day), "#{day.pickup_at} has a next day"
    assert_not_equal soon, day

    # a holiday order paid partly with credits (none in the fixtures until one is)
    mixed = entry(example: "mixed_order", href: "/admin/orders")
    assert_nil WhatsNewExamples.new(users(:kyle)).href_for(mixed)
    order = orders(:kyle_week1)
    order.update_columns(stripe_charge_amount: 5)
    order.order_items.first.update_columns(paid_with_credits: true)
    assert_equal "/admin/orders/#{order.id}", WhatsNewExamples.new(users(:kyle)).href_for(mixed)

    own = entry(example: "own_member_page", href: "/admin/users")
    assert_equal "/admin/users/#{users(:kyle).id}", WhatsNewExamples.new(users(:kyle)).href_for(own)

    page = entry(example: "whats_new_page", href: "/admin/whats_new")
    assert_equal "/admin/whats_new", WhatsNewExamples.new(users(:kyle)).href_for(page)
    assert_equal "/admin/pizza/whats_new", WhatsNewExamples.new(User.new(pizza_chef: true)).href_for(page)
  end

  test "whoever landed the PRs is credited by name, once each, to every reader" do
    WhatsNew.stub(:landers, { "octocat" => "Mona", "hubot" => "Hubot" }) do
      shared = entry(prs: [ 1, 2, 3 ], landed_by: %w[octocat hubot octocat])
      assert_equal %w[Mona Hubot], shared.as_page_json[:landed_by]
      assert_empty shared.as_page_json[:prs], "PR links are for staff"
      assert_equal 3, shared.as_page_json(show_prs: true)[:prs].size
      assert_raises(ArgumentError) { entry(prs: [ 1 ]) }
      assert_raises(ArgumentError) { entry(prs: [ 1 ], landed_by: [ "stranger" ]) }
    end
  end

  # The file itself

  test "every entry in the file loads, newest first" do
    dates = WhatsNew.all.map(&:date)
    assert_not_empty dates
    assert_equal dates.sort.reverse, dates
  end

  test "every entry in the file with PRs names who landed them" do
    WhatsNew.all.select { |e| e.prs.any? }.each { |e| assert_not_empty e.landed_by, e.title }
  end

  test "within a date the file's order stands" do
    entries = [ entry(title: "Older"), entry(date: "2026-11-02", title: "Lead"), entry(date: "2026-11-02", title: "Second") ]
    assert_equal %w[Lead Second Older], WhatsNew.newest_first(entries).map(&:title)
  end

  test "every entry's link is a real page" do
    WhatsNew.all.map(&:href).each do |href|
      assert Rails.application.routes.recognize_path(href.split(/[?#]/).first), "#{href} isn't a route"
    end
  end

  # The highlighter ignores any other shape, so a key like move_order would
  # land and silently light up nothing.
  test "every highlight is lowercase with hyphens" do
    WhatsNew.all.each { |e| assert_match WhatsNew::KEY_FORMAT, e.highlight, e.title }
  end

  # A key nobody renders is a link that lands and highlights nothing.
  test "every highlight is tagged somewhere in the app" do
    source = TAG_GLOBS.flat_map { |glob| Rails.root.glob(glob) }.map(&:read).join("\n")
    WhatsNew.all.map(&:highlight).uniq.each do |key|
      assert_match(/data-whats-new"?\s*(?:=>|:|=)\s*["']#{key}["']/, source, "no data-whats-new=\"#{key}\" in #{TAG_GLOBS.join(", ")}")
    end
  end

  test "entries use straight quotes and no em dashes" do
    WhatsNew.all.each { |e| assert_no_match(/[‘’“”—]/, "#{e.title} #{e.body}", e.title) }
  end

  # Gated areas: an entry can't announce a page to people the page refuses.
  # /admin/pizza is chefs + staff; the rest of /admin is staff only.
  GATES = [ [ "/admin/pizza", "chefs" ], [ "/admin", "admins" ] ].freeze
  WIDER = { "admins" => %w[admins], "chefs" => %w[chefs admins] }.freeze

  test "entries for gated pages are no wider than the page" do
    WhatsNew.all.each do |e|
      target = e.example == "whats_new_page" ? "/admin/pizza/whats_new" : e.href
      gate = GATES.find { |prefix, _| target.start_with?(prefix) }&.last or next
      assert_includes WIDER.fetch(gate), e.audience, "#{e.title} links to #{e.href}"
    end
  end

  # Screenshots

  test "a screenshot needs a webp name and alt text" do
    assert_raises(ArgumentError) { entry(screenshots: [ { file: "a.png", alt: "a" } ]) }
    assert_raises(ArgumentError) { entry(screenshots: [ { file: "a.webp" } ]) }
  end

  test "entry keys are unique, so each owns one screenshots folder" do
    keys = WhatsNew.all.map(&:key)
    assert_equal keys.uniq, keys
  end

  test "every listed screenshot exists, is a WebP, and isn't huge" do
    WhatsNew.all.each do |e|
      e.screenshots.each do |s|
        path = WhatsNew::SCREENSHOTS.join(e.key, s.file)
        assert path.exist?, "#{e.title}: #{path.relative_path_from(Rails.root)} is missing"
        assert s.width && s.height, "#{e.title}: #{s.file} isn't a WebP"
        assert s.width <= 1600, "#{e.title}: #{s.file} is #{s.width}px wide; resize to 1600 or less"
        assert path.size < 250.kilobytes, "#{e.title}: #{s.file} is #{path.size / 1024}KB"
      end
    end
  end

  # Both ways: nothing listed is missing, and nothing on disk goes unlisted (an
  # unlisted file is never served, but it still ships and still needs its
  # privacy check).
  test "every screenshots folder belongs to an entry that lists all of it" do
    assert WhatsNew::SCREENSHOTS.exist?, "#{WhatsNew::SCREENSHOTS} is missing, so no entry can show a screenshot"

    by_key = WhatsNew.all.index_by(&:key)
    WhatsNew::SCREENSHOTS.children.select(&:directory?).each do |dir|
      e = by_key[dir.basename.to_s]
      assert e, "#{dir.basename} matches no entry's title"
      assert_equal dir.children.map { |f| f.basename.to_s }.sort, e.screenshots.map(&:file).sort,
                   "#{e.title} doesn't list every file in its folder"
    end
  end
end
