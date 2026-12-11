require "test_helper"

# The admin pages that get opened on a phone, and the look-ups around them:
# the dashboard quick bar and folds, member search on the users index, the
# user page (Add credits up top), the pickup list and the orders index.
# Styles and behavior: app/assets/stylesheets/admin_pages.scss,
# app/javascript/entrypoints/admin_pages.ts.
class AdminPhonePagesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    menus(:week1).make_current!
    sign_in users(:kyle)
  end

  # --- head ---

  test "admin head loads the admin_pages stylesheet and script once, and adds no viewport tag" do
    get "/admin/dashboard"
    assert_response :success

    assert_select "head link[rel=stylesheet][href*='admin_pages']", 1
    assert_select "head script[src*='admin_pages']", 1
    assert_no_match(/viewport/, File.read(Rails.root.join("config/initializers/admin_pages_head.rb")))
  end

  # --- dashboard ---

  DASHBOARD_PANEL_IDS = %w[
    this-week what-to-bake order-pace pickup-days regulars drifting
    weekly-orders credits traffic low-credit special-requests new-website
  ].freeze

  test "dashboard opens with the quick bar: member search, pickup lists, menu, credits" do
    days = menus(:week1).pickup_days.to_a
    get "/admin/dashboard", params: { as_of: (days.first.pickup_at - 1.day).iso8601 }
    assert_response :success

    assert_select "#quick-bar form[action='/admin/users'][method=get] [data-user-picker=navigate][data-name=search]", 1
    # one pickup list button, the next one, not every upcoming date
    assert_select "#quick-bar a.ap-quick-pickup", 1
    assert_select "#quick-bar a.ap-quick-pickup[href=?]", "/admin/pickup_days/#{days.first.id}"
    assert_select "#quick-bar a#quick-menu[href=?]", "/admin/menus/#{menus(:week1).id}"
    assert_select "#quick-bar a#quick-credits[href^='/admin/users']"

    ids = css_select("[id]").map { |el| el["id"] }
    assert_operator ids.index("quick-bar"), :<, ids.index("this-week")
  end

  test "quick bar leads with today's pickup list and skips days that have passed" do
    thu, sat = menus(:week1).pickup_days.to_a

    get "/admin/dashboard", params: { as_of: sat.pickup_at.beginning_of_day.iso8601 }
    assert_response :success
    assert_select "#quick-bar a.ap-quick-pickup", 1
    assert_select "#quick-bar a.ap-quick-pickup.ap-btn-primary[href=?]", "/admin/pickup_days/#{sat.id}", text: "Today's pickup list"

    get "/admin/dashboard", params: { as_of: (thu.pickup_at - 2.days).iso8601 }
    assert_select "#quick-bar a.ap-quick-pickup", 1
    assert_select "#quick-bar a.ap-quick-pickup.ap-btn-primary", text: "Pickup list · #{thu.pickup_at.strftime('%a %-m/%-d')}"

    # the week is over: the last list is still one tap away
    get "/admin/dashboard", params: { as_of: (sat.pickup_at + 3.days).iso8601 }
    assert_select "#quick-bar a.ap-quick-pickup[href=?]", "/admin/pickup_days/#{sat.id}", 1
  end

  test "dashboard keeps every panel id, with the secondary panels in three folds" do
    get "/admin/dashboard"
    assert_response :success

    DASHBOARD_PANEL_IDS.each { |id| assert_select ".panel##{id}", 1, "panel ##{id}" }
    assert_select "details.ap-fold[data-ap-open=wide]", 3
    assert_select "details.ap-fold[open]", 0, "folds are shut until admin_pages.ts opens them on a wide screen"
    assert_select "details#fold-trends > summary", text: "Trends"
    assert_select "details#fold-trends .panel#order-pace"
    assert_select "details#fold-trends .panel#traffic"
    assert_select "details#fold-members .panel#regulars"
    assert_select "details#fold-members .panel#low-credit"
    assert_select "details#fold-tools .panel#new-website"
    assert_select "details#fold-tools .panel#jobs-tools form[action='/admin/dashboard/enqueue_queue_demo']"

    # what to bake is not folded, and comes before the Menu / Sales column
    assert_select "details .panel#what-to-bake", 0
    body = response.body
    assert_operator body.index('id="what-to-bake"'), :<, body.index('class="sales"')
  end

  test "special requests sit above the folds when there are any, and inside Members when there are none" do
    get "/admin/dashboard"
    assert_select "details .panel#special-requests", 0
    assert_select ".panel#special-requests tbody tr", 2

    menus(:week1).orders.update_all(comments: nil)
    get "/admin/dashboard"
    assert_select "details#fold-members .panel#special-requests", 1
  end

  test "dashboard and the pages around it carry no inline styles beyond data-driven widths" do
    [ "/admin/dashboard", "/admin/users", "/admin/users/#{users(:kyle).id}",
      "/admin/pickup_days/#{pickup_days(:w1_d1_thurs).id}" ].each do |path|
      get path
      assert_response :success
      # allowed: data-driven values (bar widths, grid column counts) and
      # ActiveAdmin's own column layout
      styled = css_select("#main_content [style]").reject do |el|
        el["class"].to_s.match?(/traffic-bar|\bcolumn\b/) || el["style"].match?(/\A(--|clear:)/)
      end
      assert_empty styled.map { |el| "#{el.name}.#{el['class']} #{el['style']}" }, "inline styles on #{path}"
    end
  end

  # --- users index: member search ---

  test "users index has one search box above the table" do
    get "/admin/users"
    assert_response :success

    # autocompletes like the Add credit picker (user_picker.tsx in navigate mode)
    assert_select "#member-search form[action='/admin/users'] [data-user-picker=navigate][data-name=search][data-autofocus=true]", 1
    assert_select "#member-search-status", 0
    body = response.body
    assert_operator body.index('id="member-search"'), :<, body.index('id="index_table_users"')
  end

  test "users index columns are slim: name, email, phone, credits, emails, last order" do
    get "/admin/users"
    assert_response :success

    headers = css_select("#index_table_users thead th").map { |th| th.text.strip }.reject(&:blank?)
    assert_equal [ "Name", "Email", "Phone", "Credits", "Emails", "Last order" ], headers

    row = css_select("#index_table_users tbody tr").find { |tr| tr.at_css("a[href='/admin/users/#{users(:kyle).id}']") }
    assert_equal users(:kyle).credits.to_s, row.at_css("td.col-credits").text.strip
    assert_equal "tel:5551234567", row.at_css("td.col-phone a")["href"]
    assert_equal %w[Menu Reminder Day-of], row.css("td.col-emails .ap-pref").map { |t| t.text.strip }
    assert_match(/ago/, row.at_css("td.col-last_order").text)
    assert_equal [ "Order for", "Edit" ], row.css("td.col-actions a").map { |a| a.text.strip }
    assert_select "#index_table_users a", text: "Delete", count: 0
  end

  # The phone card (admin_pages.scss) shows a zero balance quietly.
  test "users index marks a zero credit balance" do
    get "/admin/users"
    assert_response :success

    rows = css_select("#index_table_users tbody tr")
    balances = rows.map { |tr| tr.at_css("td.col-credits span") }
    assert balances.all?, "every credits cell wraps its number in a span"
    zero, nonzero = balances.partition { |span| span.text.strip.to_i.zero? }
    assert zero.any? && nonzero.any?, "fixtures have both"
    assert zero.all? { |span| span["class"].to_s.include?("ap-zero") }
    assert nonzero.none? { |span| span["class"].to_s.include?("ap-zero") }
  end

  test "search finds several members by an email fragment and says how many" do
    get "/admin/users", params: { search: "example.com" }
    assert_response :success

    names = css_select("#index_table_users td.col-name a.ap-name").map { |a| a.text.strip }
    assert_includes names, "Adrian Alday"
    assert_includes names, "Jess Smith"
    assert_includes names, "Kyle Fritz", "matched on the additional email"
    assert_not_includes names, "Russell Trimmer"
    assert_select "#member-search-status", text: /#{names.size} members match\s+“example.com”/
    assert_select "#member-search-status a[href='/admin/users']", text: "Clear"
    assert_select "#member-search [data-user-picker=navigate][data-query='example.com']"
  end

  test "a search with one hit goes straight to that member" do
    {
      "jes" => :jess,           # first-name fragment
      "jess smith" => :jess,    # full name
      "SMITH  jess" => :jess,   # any order, any case
      "laura@" => :ljf,         # email fragment
      "555-123-4567" => :kyle,  # phone as typed
      "(555) 123 4567" => :kyle,
      "5551234" => :kyle        # phone digits only
    }.each do |term, who|
      get "/admin/users", params: { search: term }
      assert_redirected_to "/admin/users/#{users(who).id}", "search #{term.inspect}"
    end
  end

  test "one hit does not redirect for sidebar filters, scopes or CSV" do
    get "/admin/users", params: { q: { first_name_cont: "jess" } }
    assert_response :success

    get "/admin/users", params: { search: "jess", scope: "all" }
    assert_response :success
    assert_select "#member-search-status", text: /1 member matches/

    get "/admin/users.csv", params: { search: "jess" }
    assert_response :success
    assert_equal 2, response.body.lines.size, "header + jess"
  end

  test "search and sidebar filters combine" do
    get "/admin/users", params: { search: "example.com", q: { first_name_cont: "adr" } }
    assert_response :success
    assert_equal [ "Adrian Alday" ], css_select("#index_table_users td.col-name a.ap-name").map { |a| a.text.strip }
    assert_select "#member-search input[type=hidden][name='q[first_name_cont]'][value=adr]"
  end

  test "a search with no hits says so and offers a new user" do
    get "/admin/users", params: { search: "zzyzx" }
    assert_response :success

    assert_select "#member-search-empty", text: /No members match “zzyzx”/
    assert_select "#member-search-empty a[href='/admin/users/new']", text: "New user"
    assert_select "#member-search-empty a[href='/admin/users']", text: "Clear"
    assert_select "#index_table_users", 0
    assert_select ".blank_slate", 0
  end

  test "search treats % and _ as plain characters" do
    get "/admin/users", params: { search: "%" }
    assert_response :success
    assert_select "#member-search-empty"
  end

  test "users index shows 50 a page" do
    60.times { |i| User.create!(first_name: "Page#{i}", last_name: "Member", email: "page#{i}@example.org") }

    get "/admin/users"
    assert_response :success
    assert_select "#index_table_users tbody tr", 50
  end

  test "users index query count does not grow with the number of members shown" do
    add_members_with_orders(2)
    get "/admin/users", params: { search: "nplus" } # warm up
    assert_response :success
    baseline = count_queries { get "/admin/users", params: { search: "nplus" } }

    add_members_with_orders(4, offset: 2)
    assert_queries_count(baseline) { get "/admin/users", params: { search: "nplus" } }
    assert_select "#index_table_users tbody tr", 6
    assert_select "#index_table_users td.col-credits", text: "2", count: 6
  end

  # --- user page ---

  test "user page: at a glance, then Add credits once, then orders" do
    user = users(:kyle)
    get "/admin/users/#{user.id}"
    assert_response :success

    titles = css_select("#main_content .panel > h3").map { |h| h.text.strip }
    assert_equal [ "At a glance", "Add credits", "Orders", "Credits" ], titles.first(4)
    assert_select "#react-credits", 1
    assert_select ".panel#add-credits #react-credits", 1
    assert_select ".panel#credit-history #react-credits", 0

    assert_select "#at-a-glance a[href='tel:5551234567']"
    assert_select "#at-a-glance a[href='mailto:#{user.email}']"
    assert_select "#at-a-glance a[href='mailto:meg@example.com']"
    assert_select "#at-a-glance .ap-pref", 4
  end

  test "user page title bar: Order for, Resend menu email, Edit; no Delete" do
    get "/admin/users/#{users(:kyle).id}"
    assert_response :success

    actions = css_select("#titlebar_right .action_item a").map { |a| a.text.strip }
    assert_equal [ "Order for", "Resend menu email", "Edit" ], actions
    assert_select "#titlebar_right a[href='/admin/users/#{users(:kyle).id}/edit']"
  end

  test "other resources keep their default Edit and Delete buttons" do
    order = orders(:kyle_week1)
    get "/admin/orders/#{order.id}"
    assert_response :success
    assert_select "#titlebar_right a[data-method=delete][href='/admin/orders/#{order.id}']"
  end

  test "delete lives in the danger zone, only for a member without orders" do
    get "/admin/users/#{users(:kyle).id}"
    assert_select "a[data-method=delete][href='/admin/users/#{users(:kyle).id}']", 0
    assert_select ".panel#danger-zone", text: /Members with orders can't be deleted\./

    jess = users(:jess)
    assert_empty jess.orders
    get "/admin/users/#{jess.id}"
    assert_select "#active_admin_content a[data-method=delete], #title_bar a[data-method=delete]", 1
    assert_select ".panel#danger-zone a[data-method=delete][data-confirm][href='/admin/users/#{jess.id}']", text: "Delete member"

    assert_difference "User.count", -1 do
      delete "/admin/users/#{jess.id}"
    end
  end

  test "user page shows the latest 10 orders with a link to all of them" do
    user = users(:jess)
    12.times { |i| user.orders.create!(menu: menus(:week1), comments: "order #{i}", created_at: i.days.ago) }

    get "/admin/users/#{user.id}"
    assert_select ".panel#orders tbody tr", 10
    assert_select ".panel#orders a[href='/admin/users/#{user.id}?orders=all']", text: "Show all 12 orders"

    get "/admin/users/#{user.id}?orders=all"
    assert_select ".panel#orders tbody tr", 12
    assert_select ".panel#orders .ap-show-all", 0
  end

  test "emails and version history are folded, capped at 10, with plain-language types" do
    user = users(:jess)
    12.times do |i|
      Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", subject: "Menu #{i}", sent_at: (i + 1).days.ago)
    end
    Ahoy::Message.create!(user: user, to: user.email, mailer: "MysteryMailer#surprise", subject: "Newest", sent_at: 1.minute.ago)

    get "/admin/users/#{user.id}"
    assert_response :success

    assert_select "details#emails-fold:not([open]) > summary", text: "Emails (13)"
    assert_select "details#emails-fold .panel#emails tbody tr", 10
    assert_select "details#emails-fold a[href='/admin/users/#{user.id}?emails=all']", text: "Show all 13 emails"
    headers = css_select(".panel#emails thead th").map { |th| th.text.strip }
    assert_equal [ "Sent At", "Subject", "Type", "Menu", "Opened", "Clicked" ], headers
    types = css_select(".panel#emails tbody td.col-type").map { |td| td.text.strip }
    assert_equal "MysteryMailer#surprise", types.first, "unknown mailers show as stored"
    assert_equal "Weekly menu", types.second
    assert_select "details#versions-fold:not([open]) .panel#versions"

    get "/admin/users/#{user.id}?emails=all"
    assert_select ".panel#emails tbody tr", 13
  end

  # --- pickup list ---

  test "pickup list: facts, name filter, one row per member with a toggle, and the print table" do
    thu = pickup_days(:w1_d1_thurs)
    get "/admin/pickup_days/#{thu.id}"
    assert_response :success

    facts = css_select("#pickup-facts .ap-fact").map { |f| f.css("span, strong").map { |el| el.text.strip } }
    assert_equal [ "Members", "2" ], facts[0]
    assert_equal "Items", facts[1][0]
    assert_equal [ "Pickup", "from #{thu.pickup_at.strftime('%-l:%M%P').sub(':00', '')}" ], facts[2]
    assert_select ".ap-menu-link a[href='/admin/menus/#{menus(:week1).id}']"

    assert_select "[data-ap-pickup='#{thu.pickup_at.to_date.iso8601}'] input#ap-pickup-filter[type=search]", 1
    assert_select "#ap-pickup-count", text: "0 of 2 picked up"
    assert_select "ul#pickup-rows.ap-screen-only li.ap-pickup-row", 2
    assert_select "li.ap-pickup-row[data-ap-key='#{users(:kyle).id}'][data-ap-name*='Fritz'] button.ap-pick[aria-pressed=false]", 1
    assert_select "li.ap-pickup-row[data-ap-key='#{users(:kyle).id}'] .ap-pickup-name", text: "Fritz, Kyle"
    assert_select "li.ap-pickup-row[data-ap-key='#{users(:kyle).id}'] .ap-pickup-comment", text: /cant wait for my bread/

    # paper: the table with a Sign column, left alone by the shell's card layout
    assert_select "table#pickup-list.ap-print-only[data-no-cards]", 1
    assert_equal [ "Last Name", "First Name", "Items", "Sign" ], css_select("#pickup-list thead th").map { |th| th.text.strip }
    assert_select "#pickup-list tbody tr", 2
  end

  # Maya: picked-up orders drop to the bottom, and a tally of what's still to
  # pick up sits under the list. Ticks live in the browser, so the page starts
  # with everyone open and the tally counting every item; admin_pages.ts moves
  # rows and recounts (test/javascript/admin_pages.test.ts, and the system test).
  test "pickup list: open rows first, an empty Picked up section, and a tally of what's still to pick up" do
    thu = pickup_days(:w1_d1_thurs)
    adrian_order = order_items(:a_w1_class).order
    OrderItem.create!(order: adrian_order, item: items(:classic), pickup_day: thu, quantity: 2)
    OrderItem.create!(order: orders(:kyle_week1), item: items(:pay_it_forward), pickup_day: thu)

    get "/admin/pickup_days/#{thu.id}"
    assert_response :success

    # the open list comes first, then the tally, then the picked-up section
    ids = css_select("#pickup-rows, #pickup-tally, #pickup-done-section").map { |el| el["id"] }
    assert_equal %w[pickup-rows pickup-tally pickup-done-section], ids
    assert_select "#pickup-rows li.ap-pickup-row", 2
    assert_select "#pickup-done-section.ap-screen-only[hidden] ul#pickup-done li", 0
    assert_select "#ap-picked-count", text: "0"
    assert_select "#ap-pickup-all-done[hidden]", 1

    # each row says what it takes home; pay-it-forward isn't picked up
    items_for = ->(user) { JSON.parse(css_select("li.ap-pickup-row[data-ap-key='#{user.id}']").first["data-ap-items"]) }
    assert_equal({ "Classic" => 3 }, items_for.(users(:adrian)))
    assert_equal({ "Pumpkin" => 1 }, items_for.(users(:kyle)))

    # the tally: every item still to pick up, by name, with the total
    assert_select "#pickup-tally.ap-screen-only[data-whats-new=pickup-tally]", 1
    tally = css_select("#pickup-tally li[data-ap-tally-item]").to_h do |li|
      [ li["data-ap-tally-item"], li.at_css(".ap-tally-count").text.to_i ]
    end
    assert_equal({ "Classic" => 3, "Pumpkin" => 1 }, tally)
    assert_select "#ap-tally-total", text: "4 items"

    # paper is unchanged: one table, everyone on it
    assert_select "table#pickup-list.ap-print-only tbody tr", 2
  end

  test "pickup list links to the previous and next pickup day" do
    thu, sat = pickup_days(:w1_d1_thurs), pickup_days(:w1_d2_sat)

    get "/admin/pickup_days/#{thu.id}"
    assert_select ".ap-daynav a[rel=next][href='/admin/pickup_days/#{sat.id}']", 1
    assert_select ".ap-daynav a[rel=prev]", 0

    get "/admin/pickup_days/#{sat.id}"
    assert_select ".ap-daynav a[rel=prev][href='/admin/pickup_days/#{thu.id}']", 1
    assert_select ".ap-daynav a[rel=next]", 0
  end

  test "by item tab gives each item a collapsible block with its total" do
    get "/admin/pickup_days/#{pickup_days(:w1_d1_thurs).id}"
    assert_response :success

    headings = css_select("details.ap-item[open][data-ap-open=wide] > summary h3").map { |h| h.text.strip }
    assert_operator headings.size, :>=, 1
    headings.each { |h| assert_match(/\A.+ · \d+\z/, h) }
    total = headings.sum { |h| h[/\d+\z/].to_i }
    assert_equal css_select("#pickup-facts .ap-fact strong")[1].text.to_i, total
  end

  test "a pickup day nobody ordered for says so and still has the print table" do
    day = menus(:week1).pickup_days.create!(pickup_at: Time.zone.parse("2019-01-06 3:00 PM"),
                                            order_deadline_at: Time.zone.parse("2019-01-04 10:00 PM"))
    get "/admin/pickup_days/#{day.id}"
    assert_response :success
    assert_select ".empty-state", text: /Nobody is picking up/
    assert_select "#ap-pickup-filter", 0
    assert_select "table#pickup-list tbody tr", 0
  end

  # --- orders and credit items indexes ---

  test "orders index shows 50 a page, with the order number under the menu and no id column" do
    user = users(:jess)
    55.times { |i| user.orders.create!(menu: menus(:week2), comments: "bulk #{i}") }

    get "/admin/orders"
    assert_response :success
    assert_select "#index_table_orders tbody tr", 50
    headers = css_select("#index_table_orders thead th").map { |th| th.text.strip }.reject(&:blank?)
    assert_equal %w[Menu User Items Comments Created\ At Paid], headers
    order = Order.order(id: :desc).first
    assert_select "#index_table_orders td.col-menu a.ap-ref[href='/admin/orders/#{order.id}']", text: "##{order.id}"
  end

  test "orders index folds the retail price into the paid cell for a Stripe order" do
    order = orders(:kyle_week1)
    order.update_columns(stripe_charge_amount: 5, stripe_charge_id: "ch_test")

    get "/admin/orders"
    assert_response :success
    cell = css_select("#index_table_orders tr#order_#{order.id} td.col-paid").first
    assert_match(/\$5\.00/, cell.text)
    assert_match(/Retail \$/, cell.at_css(".ap-retail").text)
  end

  test "credit items index renders without the id column" do
    get "/admin/credit_items"
    assert_response :success
    headers = css_select("#index_table_credit_items thead th").map { |th| th.text.strip }.reject(&:blank?)
    assert_equal %w[Memo Quantity User Created\ At Price], headers
  end

  private

  def add_members_with_orders(count, offset: 0)
    count.times do |n|
      i = offset + n
      user = User.create!(first_name: "Nplus#{i}", last_name: "Member", email: "nplus#{i}@example.org", phone: "410555#{1000 + i}")
      user.credit_items.create!(quantity: 3, memo: "nplus")
      order = user.orders.create!(menu: menus(:week1))
      order.order_items.create!(item: items(:classic), pickup_day: pickup_days(:w1_d1_thurs), quantity: 1)
    end
  end
end
