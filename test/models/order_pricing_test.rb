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
end
