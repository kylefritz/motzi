require "test_helper"

class UserCreditsTest < ActiveSupport::TestCase
  test "user_credits" do
    users = User.all
    rows = SqlQuery.new(:user_credits, user_ids: users.map(&:id)).execute
    balances = Hash[rows.map { |r| [ r["user_id"], r["credit_balance"] ] }]

    assert_equal users.size, rows.size, "same number of users as rows"
    assert_equal users.size, balances.size, "same number of users as balances"

    assert_equal 20, balances[users(:kyle).id]
    assert_equal 12, balances[users(:adrian).id]
    assert_equal 1, balances[users(:jess).id]
    assert_equal(-2, balances[users(:ljf).id])
  end

  test "no user ids matches nobody instead of a SQL syntax error" do
    assert_empty SqlQuery.new(:user_credits, user_ids: []).execute.to_a
    assert_empty SqlQuery.new(:user_credits, user_ids: [ nil ]).execute.to_a
  end

  test "ids are cast to integers" do
    rows = SqlQuery.new(:user_credits, user_ids: [ "#{users(:kyle).id}) or (1=1" ]).execute.to_a
    assert_equal [ users(:kyle).id ], rows.map { |r| r["user_id"] }
  end

  test "an unsaved user has no credits" do
    assert_equal 0, User.new.credits
  end
end
