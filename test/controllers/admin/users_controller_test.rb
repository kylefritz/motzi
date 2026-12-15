require "test_helper"

class Admin::UsersControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper

  def setup
    menus(:week2).make_current!
    sign_in users(:kyle)
  end

  test "get index" do
    get "/admin/users"
    assert_response :success
  end

  # users.json had no caller (the picker uses search.json) and ran a credits
  # query per member; without its template ActiveAdmin would have served every
  # column, so the index downloads only CSV.
  test "member list downloads CSV only" do
    get "/admin/users.csv"
    assert_response :success

    get "/admin/users.json"
    assert_response :unauthorized
    get "/admin/users/search.json", params: { q: "jess" }
    assert_response :success
  end

  test "get show" do
    obj = users(:kyle)
    get "/admin/users/#{obj.id}"
    assert_response :success
  end

  test "get edit" do
    obj = users(:kyle)
    get "/admin/users/#{obj.id}/edit"
    assert_response :success
  end

  test "show lists orders newest first" do
    orders(:kyle_week1).update_columns(created_at: 3.days.ago)
    orders(:kyle_week2).update_columns(created_at: 1.day.ago)

    get "/admin/users/#{users(:kyle).id}"
    assert_response :success

    hrefs = admin_panel("Orders").css("a[href^='/admin/orders/']").map { |a| a["href"] }
    assert_operator hrefs.index("/admin/orders/#{orders(:kyle_week2).id}"), :<,
                    hrefs.index("/admin/orders/#{orders(:kyle_week1).id}")
  end

  test "show lists emails newest first" do
    user = users(:kyle)
    Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", subject: "Older email", sent_at: 3.days.ago)
    Ahoy::Message.create!(user: user, to: user.email, mailer: "MenuMailer#weekly_menu_email", subject: "Newer email", sent_at: 1.day.ago)

    get "/admin/users/#{user.id}"
    assert_response :success

    subjects = admin_panel("Emails").css("tbody td.col-subject").map { |td| td.text.strip }
    assert_operator subjects.index("Newer email"), :<, subjects.index("Older email")
  end

  test "show has a credit history newest first with a running balance" do
    credit_items(:kyle).update_columns(created_at: 30.days.ago)
    orders(:kyle_week1).update_columns(created_at: 20.days.ago)

    get "/admin/users/#{users(:kyle).id}"
    assert_response :success

    ledger_rows = admin_panel("Credits").css("table.credit-ledger tbody tr")
    rows = ledger_rows.map { |tr| tr.css("td").map { |td| td.text.strip } }
    assert_equal [ "+26", "26" ], rows.last[1, 2], "oldest row is the welcome credits"
    assert_equal [ "-1", "25" ], rows[-2][1, 2], "then the week1 order"
    assert_equal users(:kyle).credits.to_s, rows.first[2], "newest row ends at the current balance"

    week1_links = ledger_rows[-2].css("a").map { |a| a["href"] }
    assert_includes week1_links, "/admin/orders/#{orders(:kyle_week1).id}"
    assert_includes week1_links, "/admin/menus/#{menus(:week1).id}"
  end

  test "credit history says who recorded each change, and a deduction without a memo reads as removed" do
    user = users(:adrian)
    PaperTrail.request(whodunnit: users(:russell).id.to_s) { user.credit_items.create!(quantity: -2) }
    PaperTrail.request(whodunnit: user.id.to_s) { user.credit_items.create!(quantity: 6, memo: "6x credits") }

    get "/admin/users/#{user.id}"
    assert_response :success

    rows = admin_panel("Credits").css("table.credit-ledger tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
    assert_includes rows, rows.find { |r| r[1] == "-2" }
    removed = rows.find { |r| r[1] == "-2" }
    assert_equal "Credits removed", removed[3]
    assert_equal "Russell", removed[4]
    assert_equal "Customer", rows.find { |r| r[1] == "+6" }[4]
  end

  test "orders panel shows the credits each credit-paid order used" do
    get "/admin/users/#{users(:kyle).id}"
    assert_response :success

    panel = admin_panel("Orders")
    headers = panel.css("thead th").map { |th| th.text.strip }
    assert_equal %w[Menu Items Paid Comments], headers
    row = panel.css("tbody tr").find { |tr| tr.css("a[href='/admin/orders/#{orders(:kyle_week1).id}']").any? }
    credits = orders(:kyle_week1).credits
    assert_equal "#{credits} #{'credit'.pluralize(credits)}", row.css("td")[headers.index("Paid")].text.strip
  end

  test "at a glance summarizes the account and drops breads per week" do
    get "/admin/users/#{users(:kyle).id}"
    assert_response :success

    glance = admin_panel("At a glance")
    assert_equal users(:kyle).credits.to_s, glance.at_css("#credit-balance").text.strip
    assert_includes glance.text, "Weekly menu"
    assert_match(/member since/i, glance.text)
    assert_not_includes response.body, "Breads Per Week"
  end

  test "show caps the credit history at 20 entries with a link to the full history" do
    user = users(:adrian)
    25.times { |i| user.credit_items.create!(quantity: 1, memo: "top-up #{i}") }

    get "/admin/users/#{user.id}"
    assert_response :success
    assert_equal 20, admin_panel("Credits").css("table.credit-ledger tbody tr").size
    assert_select "a[href=?]", "/admin/users/#{user.id}?ledger=all", text: /all 2\d entries/

    get "/admin/users/#{user.id}?ledger=all"
    assert_response :success
    assert_operator admin_panel("Credits").css("table.credit-ledger tbody tr").size, :>=, 25
  end

  test "post resend email" do
    obj = users(:kyle)
    assert_email_sent do
      post "/admin/users/#{obj.id}/resend_menu"
    end
    assert_response :redirect
  end

  # It sent in the request, noted it on the menu and dropped you on the
  # member list; now it's queued, noted on the member, and you stay put.
  test "resend menu queues the email, notes it on the member and returns to them" do
    jess = users(:jess)
    assert_enqueued_email_with MenuMailer, :weekly_menu_email, params: { menu: Menu.current, user: jess } do
      post "/admin/users/#{jess.id}/resend_menu"
    end
    assert_redirected_to "/admin/users/#{jess.id}"
    assert_equal 1, ActiveAdmin::Comment.where(resource: jess).where("body LIKE ?", "Emailed menu%").count
    assert_equal 0, ActiveAdmin::Comment.where(resource: Menu.current).count
  end

  test "delete user with orders is blocked" do
    obj = users(:kyle)
    assert obj.orders.any?, "fixture user should have orders"

    assert_no_difference "User.count" do
      delete "/admin/users/#{obj.id}"
    end
    assert_redirected_to "/admin/users"
    follow_redirect!
    assert_select ".flash_alert", text: /without orders/
  end

  # "Delete Selected" was listed in the Batch Actions menu but posted to an
  # empty action: nothing was deleted and nothing was shown. Users are deleted
  # one at a time (or from Advanced > Spam), so the option is gone.
  test "index does not offer a batch delete" do
    get "/admin/users"
    assert_response :success
    assert_select "[data-action=destroy]", count: 0
    assert_select ".batch_actions_selector", count: 0
  end

  test "a member's page has the credit reminder button" do
    get "/admin/users/#{users(:jess).id}"
    assert_select "[data-whats-new=credit-reminder] form[action='/admin/users/#{users(:jess).id}/credit_reminder']" do
      assert_select "button", text: "Email #{users(:jess).first_name} a credit reminder"
      assert_select "button[data-confirm]"
    end
  end

  test "credit reminder emails that member and says so" do
    jess = users(:jess)
    assert_enqueued_email_with ReminderMailer, :credit_balance_email, params: { user: jess } do
      post "/admin/users/#{jess.id}/credit_reminder"
    end
    assert_redirected_to "/admin/users/#{jess.id}"
    assert_match "Emailed #{jess.name} a credit reminder", flash[:notice]
    assert_equal 1, ActiveAdmin::Comment.where(resource: jess).where("body LIKE ?", "Emailed%credit reminder%").count
  end

  test "credit reminder is for admins only" do
    sign_out :user
    sign_in users(:ljf)
    assert_no_enqueued_emails do
      post "/admin/users/#{users(:jess).id}/credit_reminder"
    end
    assert_response :redirect
  end

  private

  def admin_panel(title)
    css_select(".panel").find { |panel| panel.at_css("h3")&.text&.strip == title } ||
      flunk("no admin panel titled #{title.inspect}")
  end
end
