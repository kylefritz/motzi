# A pizza order on the house, entered in the kitchen (Orders → Comp an
# order). It's a real order for a real customer, so it shows on Tonight, the
# labels and prep like any other, and in the customer's account; it's $0
# (stripe_charge_amount 0, so it spends no credits) and comped, so Accounting
# leaves it out of the chef's sales and payout.
#
# Like moving an order, the kitchen may put it at a time that's full: only the
# member checkout holds to slot_capacity, max_per_order and topping stock.
class PizzaComp
  class Error < StandardError; end

  # pies: [{ item_id:, modifier_ids: [] }, ...], one per pie
  def self.place!(menu:, customer:, comped_by:, pickup_day_id:, pickup_slot_at:, pies:, comments: nil)
    new(menu).place!(customer:, comped_by:, pickup_day_id:, pickup_slot_at:, pies:, comments:)
  end

  # Who the comp is for. An existing customer by id; otherwise a new one by
  # name, with an email if they gave one (a member with that email is them).
  # Without an email they get a no-email account (User.create_no_email!), the
  # same one as last time when the phone number matches.
  def self.customer_for!(user_id: nil, first_name: nil, last_name: nil, email: nil, phone: nil)
    return User.find(user_id) if user_id.present?

    first_name = first_name.to_s.strip
    last_name = last_name.to_s.strip
    email = email.to_s.strip.downcase
    phone = phone.to_s.strip
    raise Error, "Enter their first name" if first_name.blank?

    if email.present?
      raise Error, "That email doesn't look right" unless email.match?(Devise.email_regexp)
      raise Error, "Enter their real email, or leave it blank" if User.no_email_address?(email)

      existing = User.find_by(email: email)
      return existing.tap { |u| u.update!(phone: phone) if u.phone.blank? && phone.present? } if existing

      return User.create_guest!(first_name: first_name, last_name: last_name.presence, email: email,
                                phone: phone.presence, mailing_list: false)
    end

    User.find_no_email_by_phone(phone) ||
      User.create_no_email!(first_name: first_name, last_name: last_name.presence, phone: phone)
  end

  def initialize(menu)
    @menu = menu
  end

  def place!(customer:, comped_by:, pickup_day_id:, pickup_slot_at:, pies:, comments:)
    day = @menu.pickup_days.find_by(id: pickup_day_id)
    raise Error, "Pick a night" unless day

    slot = slot_for(day, pickup_slot_at)
    cart_items = cart_for(day, pies)

    Order.transaction do
      StripeCheckout::Fulfillment.create_order!(
        menu: @menu, user: customer, comments: comments.to_s.strip.presence, cart_items: cart_items,
        payment: StripeCheckout::Payment.free, pickup_slot_at: slot, comped_by: comped_by,
        source: "pizza_comp"
      ).tap do |order|
        # it's the kitchen's own order: nothing NEW to tap
        order.update!(kitchen_seen_at: Time.zone.now)
      end
    end
  end

  private

  def slot_for(day, requested)
    return nil unless day.slotted?

    at = Time.zone.parse(requested.to_s) if requested.present?
    slot = at && day.slot_times.find { |t| t.to_i == at.to_i }
    raise Error, "Pick a pickup time" unless slot

    slot
  rescue ArgumentError
    raise Error, "Pick a pickup time"
  end

  def cart_for(day, pies)
    pies = Array(pies).select { |pie| pie[:item_id].present? }
    raise Error, "Pick at least one pizza" if pies.empty?

    on_menu = @menu.menu_items.pluck(:item_id).to_set
    allowed = MenuItemModifier.joins(:menu_item).where(menu_items: { menu_id: @menu.id })
                              .pluck("menu_items.item_id", :modifier_id).to_set
    pies.map do |pie|
      item_id = pie[:item_id].to_i
      raise Error, "That pizza isn't on this week's menu" unless on_menu.include?(item_id)

      modifier_ids = Array(pie[:modifier_ids]).compact_blank.map(&:to_i).uniq.sort
      modifier_ids.each do |modifier_id|
        next if allowed.include?([ item_id, modifier_id ])

        raise Error, "#{Item.find(item_id).name} can't have #{Modifier.find_by(id: modifier_id)&.name || 'that topping'}"
      end
      { item_id: item_id, quantity: 1, pickup_day_id: day.id, modifier_ids: modifier_ids }
    end
  end
end
