require "test_helper"

class OrderPricingTest < ActiveSupport::TestCase
  setup do
    @menu = menus(:week2)
    menu_items(:w2_donut).update!(pay_what_you_can: false)
  end

  test "fixed lines set the minimum; pay what you can lines are suggestions" do
    pricing = pricing_for({ item_id: items(:donuts).id, quantity: 2 },
                          { item_id: items(:classic).id, quantity: 1 },
                          { item_id: items(:rye).id, quantity: 1 })

    assert_equal BigDecimal("12"), pricing.fixed_subtotal
    assert_equal BigDecimal("12"), pricing.minimum
    assert_equal BigDecimal("262"), pricing.maximum
    assert_equal "The minimum for this order is $12.00 (Donuts is a fixed price)", pricing.minimum_message
  end

  test "below_minimum? compares in cents" do
    pricing = pricing_for({ item_id: items(:donuts).id, quantity: 1 })

    assert pricing.below_minimum?(5.99)
    refute pricing.below_minimum?(6)
    refute pricing.below_minimum?(6.001)
    refute pricing.below_minimum?(100)
  end

  test "an all pay what you can cart has no minimum" do
    pricing = pricing_for({ item_id: items(:classic).id, quantity: 3 },
                          { item_id: Item::PAY_IT_FORWARD_ID, quantity: 1 })

    assert_equal 0, pricing.minimum
    refute pricing.below_minimum?(0)
  end

  test "with the shop's pay what you can off, every line is fixed" do
    pricing = pricing_for({ item_id: items(:classic).id, quantity: 1 },
                          { item_id: items(:donuts).id, quantity: 1 },
                          shop_pay_what_you_can: false)

    assert_equal BigDecimal("11"), pricing.minimum
    assert_empty pricing.lines.select(&:pay_what_you_can)
    assert_equal "The minimum for this order is $11.00 (Classic and Donuts are fixed prices)", pricing.minimum_message
  end

  test "an item on another menu's fixed list stays pay what you can here" do
    MenuItem.create!(menu: menus(:week1), item: items(:classic), pay_what_you_can: false)
    pricing = pricing_for({ item_id: items(:classic).id, quantity: 1 })

    assert_equal 0, pricing.minimum
  end

  private

  def pricing_for(*cart_items, shop_pay_what_you_can: true)
    OrderPricing.new(menu: @menu, cart_items:, shop_pay_what_you_can:)
  end

  test "a pre-order pie in credits: its credits plus its toppings at its credit value, rounded up (#489)" do
    pie = Item.new(name: "Pie", price: 30, credits: 4) # $7.50 a credit
    topping = ->(price) { Modifier.new(name: "t", price: price) }

    assert_equal 4, OrderPricing.preorder_credits(pie, [])
    assert_equal 4, OrderPricing.preorder_credits(pie, [ topping.call(0) ]), "free toppings are free"
    assert_equal 5, OrderPricing.preorder_credits(pie, [ topping.call(2) ])
    assert_equal 5, OrderPricing.preorder_credits(pie, [ topping.call(4), topping.call(2) ])
    assert_equal 5, OrderPricing.preorder_credits(pie, [ topping.call(7.5) ]), "exactly one credit"
    assert_equal 6, OrderPricing.preorder_credits(pie, [ topping.call(4), topping.call(4) ])
    assert_nil OrderPricing.preorder_credits(Item.new(price: 30, credits: 0), []), "no credit price"
  end

  # --- comp links (CompLink) ---

  test "a bakery comp pays only for Motzi's items: never a maker's fixed-price item or pay it forward" do
    pricing = pricing_for({ item_id: items(:donuts).id, quantity: 2 }, # $12 fixed (a maker's)
                          { item_id: items(:classic).id, quantity: 1 }, # $5 Motzi
                          { item_id: items(:rye).id, quantity: 1 },     # $5 Motzi
                          { item_id: Item::PAY_IT_FORWARD_ID, quantity: 1 })

    assert_equal BigDecimal("10"), pricing.comp_eligible_subtotal
    assert_equal BigDecimal("10"), pricing.comp_applied(40), "up to what it may pay for"
    assert_equal BigDecimal("7.5"), pricing.comp_applied(7.5), "or the whole balance"
    assert_equal BigDecimal("12"), pricing.minimum_after_comp(40), "the maker's donuts stay on the card"
    assert pricing.below_minimum?(11.99, comp: 40)
    refute pricing.below_minimum?(12, comp: 40)
  end

  test "with the shop's pay what you can off, a bakery comp lowers the card's minimum" do
    pricing = pricing_for({ item_id: items(:classic).id, quantity: 2 }, # $10 Motzi, fixed while the setting is off
                          { item_id: items(:donuts).id, quantity: 1 },  # $6 a maker's
                          shop_pay_what_you_can: false)

    assert_equal BigDecimal("16"), pricing.minimum
    assert_equal BigDecimal("10"), pricing.comp_applied(25)
    assert_equal BigDecimal("6"), pricing.minimum_after_comp(25)
    assert_equal BigDecimal("12"), pricing.minimum_after_comp(4)
    assert_equal "The minimum for this order is $12.00 after your $4.00 comp (Classic and Donuts are fixed prices)",
                 pricing.minimum_message(comp: 4)
  end

  test "a pizza comp pays for everything, toppings too" do
    menu = menus(:pizza_night)
    cart = [ { item_id: items(:plain_red).id, quantity: 1, modifier_ids: [ modifiers(:pepperoni).id ] },
             { item_id: items(:sweet_spicy).id, quantity: 1, modifier_ids: [] } ]
    pricing = OrderPricing.new(menu: menu, cart_items: cart)

    assert_equal BigDecimal("63"), pricing.minimum
    assert_equal BigDecimal("63"), pricing.comp_eligible_subtotal
    assert_equal BigDecimal("40"), pricing.comp_applied(40)
    assert_equal BigDecimal("23"), pricing.minimum_after_comp(40)
    assert_equal 0, pricing.minimum_after_comp(100)
  end
end
