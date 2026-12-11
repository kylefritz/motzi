# Splits a holiday cart between a member's credits and their card ("Apply
# credits" at holiday checkout). Credits pay for the menu's subscriber items
# that have a credit price, one at a time in cart order, until the balance
# runs out; everything else (and any eligible item the balance can't cover)
# goes on the card. A line the balance only partly covers is split in two:
# the covered units are a credit line, the rest a card line.
#
# app/javascript/packs/menu/creditSplit.ts mirrors this so checkout can show
# "N credits applied" and "$X on card" before paying; the server has the
# final say and refuses an order whose split changed since the page was shown.
class CreditAllocation
  attr_reader :cart_items, :credit_items, :card_items, :credits

  # Item ids on the menu that credits may pay for: subscriber items with a
  # credit price. Pay it forward isn't a menu item, so it never qualifies.
  def self.eligible_item_ids(menu)
    menu.menu_items.joins(:item)
        .where(subscriber: true)
        .where("items.credits > 0")
        .pluck(:item_id)
        .to_set
  end

  # cart_items: OrdersController's order item attribute hashes. balance: the
  # credits the member may spend (never below 0).
  def initialize(menu:, cart_items:, balance:)
    eligible = self.class.eligible_item_ids(menu)
    item_credits = Item.where(id: cart_items.map { |attrs| attrs[:item_id].to_i }).pluck(:id, :credits).to_h
    remaining = [ balance.to_i, 0 ].max

    @credit_items = []
    @card_items = []
    @cart_items = []
    cart_items.each do |attrs|
      quantity = attrs[:quantity].to_i
      unit = item_credits[attrs[:item_id].to_i].to_i
      covered = eligible.include?(attrs[:item_id].to_i) && unit.positive? ? [ quantity, remaining / unit ].min : 0
      remaining -= covered * unit

      if covered.positive?
        line = attrs.merge(quantity: covered, credits: unit, paid_with_credits: true)
        @credit_items << line
        @cart_items << line
      end
      if quantity > covered
        line = attrs.merge(quantity: quantity - covered, paid_with_credits: false)
        @card_items << line
        @cart_items << line
      end
    end
    @credits = @credit_items.sum { |attrs| attrs[:credits] * attrs[:quantity] }
  end
end
