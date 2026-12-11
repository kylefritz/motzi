require "test_helper"

class CreditAllocationTest < ActiveSupport::TestCase
  setup do
    @menu = Menu.create!(name: "Holiday Orders", week_id: "26w51", menu_type: "holiday")
    @day = @menu.pickup_days.create!(pickup_at: 3.days.from_now, order_deadline_at: 2.days.from_now)
    @bread = add_item("Classic", credits: 1, subscriber: true)
    @double = add_item("Double", credits: 2, subscriber: true)
    @special = add_item("Gingerbread", credits: 1, subscriber: false)
  end

  test "credits pay for subscriber items in cart order until they run out; a line can be split" do
    allocation = allocate([ line(@special, 1), line(@bread, 2), line(@double, 1), line(@bread, 1) ], balance: 4)

    assert_equal 4, allocation.credits
    assert_equal [ [ @bread.id, 2 ], [ @double.id, 1 ] ], pairs(allocation.credit_items)
    assert_equal [ [ @special.id, 1 ], [ @bread.id, 1 ] ], pairs(allocation.card_items)
    assert allocation.credit_items.all? { |attrs| attrs[:paid_with_credits] }
  end

  test "a partly covered line becomes a credit line and a card line" do
    allocation = allocate([ line(@bread, 3) ], balance: 2)
    assert_equal [ [ @bread.id, 2, true ], [ @bread.id, 1, false ] ],
                 allocation.cart_items.map { |attrs| [ attrs[:item_id], attrs[:quantity], attrs[:paid_with_credits] ] }
  end

  test "an item costing more credits than are left goes on the card" do
    allocation = allocate([ line(@double, 1), line(@bread, 1) ], balance: 1)
    assert_equal [ [ @bread.id, 1 ] ], pairs(allocation.credit_items)
    assert_equal [ [ @double.id, 1 ] ], pairs(allocation.card_items)
  end

  test "no balance, or a negative one, applies nothing" do
    [ 0, -3 ].each do |balance|
      allocation = allocate([ line(@bread, 2) ], balance: balance)
      assert_equal 0, allocation.credits
      assert_empty allocation.credit_items
    end
  end

  test "pay it forward is never paid with credits" do
    allocation = allocate([ { item_id: Item::PAY_IT_FORWARD_ID, quantity: 1, pickup_day_id: @day.id, modifier_ids: [] } ], balance: 5)
    assert_equal 0, allocation.credits
  end

  test "the Stripe metadata cart keeps which lines credits paid for" do
    cart = allocate([ line(@bread, 3), line(@special, 1) ], balance: 2).cart_items
    encoded = StripeCheckout.encode_cart(cart)
    assert_equal "#{@bread.id}:#{@day.id}:2::c,#{@bread.id}:#{@day.id}:1,#{@special.id}:#{@day.id}:1", encoded

    decoded = StripeCheckout.decode_cart(encoded)
    assert_equal [ true, nil, nil ], decoded.map { |attrs| attrs[:paid_with_credits] }
    assert_equal [ 2, 1, 1 ], decoded.map { |attrs| attrs[:quantity] }
    # carts from before this change still read the same
    assert_equal [ { item_id: 1, pickup_day_id: 2, quantity: 3, modifier_ids: [ 4, 5 ] } ], StripeCheckout.decode_cart("1:2:3:4.5")
  end

  private

  def add_item(name, credits:, subscriber:)
    item = Item.create!(name: name, description: name, price: 8, credits: credits)
    @menu.menu_items.create!(item: item, subscriber: subscriber, marketplace: true)
    item
  end

  def line(item, quantity)
    { item_id: item.id, quantity: quantity, pickup_day_id: @day.id, modifier_ids: [] }
  end

  def allocate(cart, balance:)
    CreditAllocation.new(menu: @menu, cart_items: cart, balance: balance)
  end

  def pairs(lines)
    lines.map { |attrs| [ attrs[:item_id], attrs[:quantity] ] }
  end
end
