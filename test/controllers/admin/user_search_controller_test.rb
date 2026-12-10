require "test_helper"

# GET /admin/users/search.json: the member picker on the credit item and
# order forms (UserSearch, app/sql_queries/admin_user_search.sql.erb).
class Admin::UserSearchControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def search(params)
    get "/admin/users/search.json", params: params
    assert_response :success
    response.parsed_body
  end

  def ids(rows)
    rows.map { |r| r["id"] }
  end

  test "non-admins and signed-out visitors get no results" do
    get "/admin/users/search.json", params: { q: "kyle" }
    assert_response :unauthorized
    refute_includes response.body, "Fritz"

    sign_in users(:ljf)
    get "/admin/users/search.json", params: { q: "kyle" }
    assert_response :redirect
    refute_includes response.body, "Fritz"
  end

  test "matches first name, last name, email and additional email, any case, partial" do
    sign_in users(:kyle)

    assert_includes ids(search(q: "LAUR")), users(:ljf).id
    assert_includes ids(search(q: "flam")), users(:ljf).id
    assert_includes ids(search(q: "adrian@ex")), users(:adrian).id
    assert_includes ids(search(q: "meg@")), users(:kyle).id, "additional email"
    assert_empty search(q: "zzzz-nobody")
  end

  test "every word must match, in any field" do
    sign_in users(:kyle)

    assert_equal [ users(:ljf).id ], ids(search(q: "flamm laura"))
    assert_empty search(q: "laura alday")
  end

  test "LIKE wildcards in the query are literal" do
    sign_in users(:kyle)

    assert_empty search(q: "%")
    assert_empty search(q: "_")
  end

  test "blank query returns nothing" do
    sign_in users(:kyle)

    assert_empty search(q: "  ")
    assert_empty search({})
  end

  test "rows carry credit balance and order context, camelCased" do
    sign_in users(:kyle)
    ljf = users(:ljf)
    latest = orders(:ljf_passover)
    latest.update_columns(created_at: 2.days.ago)
    orders(:ljf_week1).update_columns(created_at: 1.year.ago)

    row = search(q: "laura@example.com").first

    assert_equal ljf.id, row["id"]
    assert_equal "Laura Flamm", row["name"]
    assert_equal "laura@example.com", row["email"]
    assert_equal ljf.credits, row["creditBalance"]
    assert_equal 1, row["recentOrders"]
    assert_equal latest.menu.name, row["lastMenuName"]
    assert_in_delta latest.created_at, Time.zone.parse(row["lastOrderAt"]), 1.second
    assert_equal true, row["receiveWeeklyMenu"]
  end

  test "members who ordered recently rank first" do
    sign_in users(:kyle)
    # Every fixture user has an example.com email; Laura's orders are old,
    # Adrian has one recent order, Jess none.
    Order.where(user: users(:ljf)).update_all(created_at: 1.year.ago)
    Order.where(user: users(:adrian)).update_all(created_at: 1.week.ago)
    Order.where(user: users(:jess)).delete_all

    ranked = ids(search(q: "example.com"))

    assert_operator ranked.index(users(:adrian).id), :<, ranked.index(users(:ljf).id)
    assert_operator ranked.index(users(:ljf).id), :<, ranked.index(users(:jess).id),
      "an old order still beats no order"
  end

  test "an exact email match ranks first" do
    sign_in users(:kyle)
    Order.where(user: users(:jess)).delete_all

    assert_equal users(:jess).id, ids(search(q: "jess@example.com")).first
  end

  test "returns at most 10" do
    sign_in users(:kyle)
    12.times { |i| User.create!(first_name: "Many", last_name: "Member#{i}", email: "many#{i}@example.com") }

    assert_equal 10, search(q: "many").size
  end

  test "ids looks up a member directly, for the prefill" do
    sign_in users(:kyle)

    rows = search(ids: users(:jess).id.to_s)

    assert_equal [ users(:jess).id ], ids(rows)
    assert_equal users(:jess).credits, rows.first["creditBalance"]
  end
end
