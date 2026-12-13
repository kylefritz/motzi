require "test_helper"

class CompLinkTest < ActiveSupport::TestCase
  setup do
    @sam = User.create!(first_name: "Sam", last_name: "Beans", email: "sam@example.com")
    @menu = menus(:pizza_night)
  end

  def link!(amount, kind: "pizza", claimed_by: @sam)
    CompLink.create!(kind: kind, amount: amount, created_by: users(:russell), claimed_by: claimed_by,
                     claimed_at: (Time.current if claimed_by))
  end

  def order!(user = @sam)
    Order.create!(user: user, menu: @menu, stripe_charge_amount: 0)
  end

  test "a new link gets an unguessable token and starts open" do
    link = CompLink.create!(kind: "bakery", amount: 20)
    assert_operator link.token.length, :>=, 22
    assert_equal :open, link.status
    refute_equal link.token, CompLink.create!(kind: "bakery", amount: 20).token
  end

  test "amount must be positive and at most $500; kind pizza or bakery" do
    refute CompLink.new(kind: "pizza", amount: 0).valid?
    refute CompLink.new(kind: "pizza", amount: 501).valid?
    refute CompLink.new(kind: "brunch", amount: 10).valid?
    assert CompLink.new(kind: "bakery", amount: 500).valid?
  end

  test "balance counts claimed, uncancelled links of the kind, less what's been spent" do
    link!(40)
    link!(10)
    link!(15, kind: "bakery")
    link!(99).cancel!
    link!(50, claimed_by: nil) # not claimed: nobody's

    assert_equal BigDecimal("50"), CompLink.balance(@sam, "pizza")
    assert_equal BigDecimal("15"), @sam.comp_balance("bakery")
  end

  test "redeem! spends the oldest link first, across links, and records it on the order" do
    first = link!(30)
    second = link!(20)
    order = order!

    spent = CompLink.redeem!(user: @sam, kind: "pizza", order: order, amount: 45)
    assert_equal BigDecimal("45"), spent
    assert_equal BigDecimal("45"), order.reload.comp_amount
    assert_equal [ [ first.id, BigDecimal("30") ], [ second.id, BigDecimal("15") ] ],
                 order.comp_redemptions.order(:id).pluck(:comp_link_id, :amount)
    assert_equal 0, first.remaining
    assert_equal BigDecimal("5"), second.remaining
    assert_equal :used, first.status
    assert_equal :active, second.status
  end

  test "redeem! never spends more than is left" do
    link!(25)
    CompLink.redeem!(user: @sam, kind: "pizza", order: order!, amount: 20)

    spent = CompLink.redeem!(user: @sam, kind: "pizza", order: order!, amount: 20)
    assert_equal BigDecimal("5"), spent, "only $5 was left"
    assert_equal 0, CompLink.balance(@sam, "pizza")
  end

  test "deleting an order gives its comp back to the link" do
    link = link!(40)
    order = order!
    CompLink.redeem!(user: @sam, kind: "pizza", order: order, amount: 30)
    assert_equal BigDecimal("10"), link.remaining

    order.destroy!
    assert_equal BigDecimal("40"), link.remaining
  end

  test "claim! gives an open link to the first member, and only them" do
    link = link!(40, claimed_by: nil)
    other = users(:jess)

    assert link.claim!(@sam)
    assert link.claim!(@sam), "claiming again as the same member is fine"
    refute link.claim!(other)
    assert_equal @sam, link.reload.claimed_by
  end

  test "a cancelled link can't be claimed" do
    link = link!(40, claimed_by: nil)
    link.cancel!
    refute link.claim!(@sam)
    assert_nil link.reload.claimed_by
  end

  test "the message to send names the recipient and has the link" do
    link = CompLink.create!(kind: "pizza", amount: 40, recipient_name: "Sam Beans")
    assert_match(/\AHi Sam! Here's \$40.00 of pizza from .+: http.+\/comp\/#{link.token}\z/, link.message)
  end
end
