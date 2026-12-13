# Prices a cart for a card-paid (marketplace or holiday) order (#412).
#
# Each line is either pay what you can, where the item's price is only a
# suggestion and the customer may pay less (even $0), or fixed, where the
# item's price is owed in full (money that goes to a guest chef or vendor, or a
# price that has to hold). The menu item's pay_what_you_can flag decides which;
# with the shop's pay_what_you_can setting off, every line is fixed.
#
# The minimum the customer may pay is the fixed subtotal. Tips are added on the
# client and arrive folded into the price, so they only ever push the amount
# further above the minimum.
class OrderPricing
  # Upper bound on what we'll charge beyond the minimum, so a typo like 7000
  # for 70 can't run up a card. Measured from the minimum so a cart of
  # fixed-price items can always be paid for.
  MAX_ABOVE_MINIMUM = 250

  # modifiers are a line's toppings (#449); each adds its price per item.
  # comp_eligible: a comp link may pay for the line (#comp_eligible_subtotal).
  Line = Data.define(:item, :quantity, :pay_what_you_can, :modifiers, :comp_eligible) do
    def unit_price
      item.price + modifiers.sum(BigDecimal("0"), &:price)
    end

    def subtotal
      unit_price * quantity
    end
  end

  attr_reader :lines

  # Credits one pre-order pie costs a member paying with credits (#489): the
  # item's credits, plus its toppings' dollars at the item's credit value
  # (price ÷ credits), rounded up. A $30, 4-credit pie is $7.50 a credit, so
  # $4 + $2 of toppings is 1 more credit (5) and $4 + $4 is 2 more (6). nil
  # when the item has no credit price.
  def self.preorder_credits(item, modifiers)
    return if item.credits.to_i <= 0 || item.price.to_d <= 0

    topping_dollars = modifiers.sum(BigDecimal("0"), &:price)
    item.credits + (topping_dollars.to_r * item.credits / item.price.to_r).ceil
  end

  # cart_items are the attribute hashes OrdersController builds for order
  # items: { item_id:, quantity:, pickup_day_id:, modifier_ids: }. Every
  # line on a pre-order menu is fixed: that money is the guest chef's.
  def initialize(menu:, cart_items:, shop_pay_what_you_can: Setting.shop.pay_what_you_can)
    item_ids = cart_items.map { |attrs| attrs[:item_id].to_i }
    items = Item.where(id: item_ids).index_by(&:id)
    fixed_item_ids = menu.menu_items.where(item_id: item_ids, pay_what_you_can: false).pluck(:item_id).to_set
    modifiers = menu.modifiers.where(id: cart_items.flat_map { |attrs| Array(attrs[:modifier_ids]) }).index_by(&:id)

    @lines = cart_items.filter_map do |attrs|
      item = items[attrs[:item_id].to_i]
      next unless item

      pay_what_you_can = shop_pay_what_you_can && !menu.preorder? && !fixed_item_ids.include?(item.id)
      line_modifiers = Array(attrs[:modifier_ids]).filter_map { |id| modifiers[id.to_i] }
      # Comp links pay for anything on a pizza menu. On the bakery's menus
      # only for what Motzi makes: its pay-what-you-can items (whatever the
      # shop's setting), never a fixed-price item (a vendor's or guest chef's)
      # or pay it forward.
      comp_eligible = menu.preorder? || (item.id != Item::PAY_IT_FORWARD_ID && !fixed_item_ids.include?(item.id))
      Line.new(item:, quantity: attrs[:quantity].to_i, pay_what_you_can:, modifiers: line_modifiers, comp_eligible:)
    end
  end

  def fixed_lines
    lines.reject(&:pay_what_you_can)
  end

  def fixed_subtotal
    fixed_lines.sum(BigDecimal("0"), &:subtotal)
  end

  def minimum
    fixed_subtotal
  end

  def maximum
    minimum + MAX_ABOVE_MINIMUM
  end

  def below_minimum?(price, comp: 0)
    to_cents(price) < to_cents(minimum_after_comp(comp))
  end

  # e.g. "The minimum for this order is $60.00 (pizza is a fixed price)"
  def minimum_message(comp: 0)
    names = fixed_lines.map { |line| line.item.name }.uniq
    reason = names.size == 1 ? "#{names.first} is a fixed price" : "#{names.to_sentence} are fixed prices"
    after = " after your #{format_money(comp_applied(comp))} comp" if comp_applied(comp).positive?
    "The minimum for this order is #{format_money(minimum_after_comp(comp))}#{after} (#{reason})"
  end

  # --- Comp links (CompLink) ---

  # What a comp link may pay for: the whole order on a pizza menu, only
  # Motzi's own items on the bakery's
  def comp_eligible_subtotal
    lines.select(&:comp_eligible).sum(BigDecimal("0"), &:subtotal)
  end

  # How much of a comp balance this order spends: all it can, up to what the
  # comp may pay for
  def comp_applied(balance)
    [ balance.to_d, comp_eligible_subtotal ].min.clamp(0, nil).round(2)
  end

  # The card's minimum once the comp is spent. A comp pays fixed-price lines
  # it may cover first (a pizza; a Motzi item when the shop's pay what you
  # can is off), since only those set a minimum; a vendor's item is never
  # covered, so the card always pays at least those.
  def minimum_after_comp(balance)
    fixed_eligible = fixed_lines.select(&:comp_eligible).sum(BigDecimal("0"), &:subtotal)
    minimum - [ comp_applied(balance), fixed_eligible ].min
  end

  def maximum_after_comp(balance)
    minimum_after_comp(balance) + MAX_ABOVE_MINIMUM
  end

  private

  def to_cents(amount)
    (BigDecimal(amount.to_s) * 100).round
  end

  def format_money(amount)
    format("$%.2f", amount)
  end
end
