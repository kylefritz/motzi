class OrdersController < ApplicationController
  class OrderError < StandardError;end

  include UserHashidable
  include RenderCurrentOrder
  include StripeCheckoutResponses

  def current_user_or_create_user
    if !params.include?(:email)
      require_hashid_user_or_devise_user!
      return current_user
    end

    if (existing_user = User.find_by(email: params.fetch(:email).strip.downcase)).present?
      # The member this request already names (their menu-email link, ?uid=,
      # or signed in) typing their own email: it's them, whatever they pay,
      # including $0 with pay what you can (error_events #4157, #4158, #4165,
      # #4169).
      return existing_user if existing_user == current_user

      # Otherwise guest checkout may only attach to an existing account for a
      # genuinely paid marketplace order. Without this, an unauthenticated
      # request could place a credit-spending or free order in any member's
      # name just by knowing their email. A returning member must sign in.
      unless paid_marketplace_order?
        raise OrderError.new(
          "That email belongs to a Motzi member. To order without paying by card, " \
          "open the menu from your menu email or sign in first"
        )
      end
      return existing_user
    end

    User.create_guest!(params.permit(:first_name, :last_name, :email, :phone, :mailing_list))
  end

  def create
    # Finishing a card payment after 3D Secure: the money has moved, so the
    # order is recorded from the payment, without re-running checkout.
    return record_paid_order if params[:payment_intent_id].present?

    target_menu = params[:menu_id].present? ? Menu.find(params[:menu_id]) : Menu.current

    open_menu_ids = [ Menu.current.id, Menu.current_holiday&.id ]
    # pre-orders take orders from admins only until launch (Setting.preorders_public)
    open_menu_ids << Menu.current_preorder&.id if Setting.preorders_public?
    open_menu_ids.compact!
    # a pizza chef may try any pizza week before it opens; closed is closed
    staff_preview = target_menu.preorder? && pizza_previewer?
    unless current_admin_user.present? || staff_preview || target_menu.id.in?(open_menu_ids)
      return render_validation_failed("this menu is not available for ordering")
    end

    @menu = target_menu

    if current_admin_user.blank?
      # a pizza night may take orders during service, after its deadline
      return render_ordering_closed if @menu.ordering_closed? && !@menu.in_service?
      return render_not_open_yet if @menu.not_open_yet? && !staff_preview
    end

    # validated up front so a bad cart never creates an order
    cart_items = order_item_attrs_for_cart(@menu, params.fetch(:cart))
    if @menu.preorder?
      pickup_slot_at = pickup_slot_for_cart(@menu, cart_items)
    else
      reject_closed_pickup_days!(@menu, cart_items)
    end
    if pay_with_credits? && !Setting.pizza_credits?
      # credits for pizza are switched off for now (Setting.pizza_credits)
      raise OrderError.new("Pizza can't be paid for with credits right now. Please pay by card")
    end
    if comp_order?
      # on the house (users.free_pizza): nothing to price or charge
    elsif pay_with_credits?
      # a member's credits instead of a card (#489): no charge, so no price
      assign_preorder_credits!(@menu, cart_items)
    elsif apply_credits?
      # credits first, the rest on the card: priced once the balance is
      # read under the lock (apply_holiday_credits!)
      require_member_for_credits!
    else
      pricing = OrderPricing.new(menu: @menu, cart_items: cart_items)
      enforce_minimum_price!(pricing)
    end

    @user, @order = Order.transaction do
      # Advisory lock prevents race condition where two simultaneous requests
      # both pass the duplicate check before either commits.
      lock_member_menu!(current_user&.id, @menu.id)

      # one order per member per menu, except pre-orders: one order is one
      # pickup time, and a member may book several (#489)
      if !@menu.preorder? && current_user&.order_for_menu(@menu).present?
        logger.warn "user=#{current_user.email} already placed an order for menu #{@menu.id}. returning current order"
        return render_current_order
      end
      if params.fetch(:cart).empty?
        raise OrderError.new("Add an item to your cart")
      end
      if @menu.preorder?
        # pizzas have no stock of their own: the slots and toppings cap them (#489)
        enforce_preorder_limits!(@menu, cart_items, pickup_slot_at)
      else
        enforce_item_limits!(@menu, cart_items)
      end
      user = current_user_or_create_user
      require_phone!(user) if @menu.preorder?
      enforce_credit_balance!(user, cart_items) if pay_with_credits?

      # figure out if we need to charge this person or if we're using credits
      comped_by = nil
      if comp_order?
        # only a member with free pizza, ordering for themselves
        unless user == current_user && user&.free_pizza?
          raise OrderError.new("Pizza on the house is only for members it's been turned on for. Please pay by card")
        end
        payment = StripeCheckout::Payment.free
        comped_by = user
      elsif apply_credits?
        cart_items, payment = apply_holiday_credits!(user, cart_items)
      elsif !pay_with_credits? && params[:price].present?
        # pay what you can: the customer sets the price, which
        # enforce_minimum_price! has already checked covers fixed-price items
        price_cents = StripeCheckout.to_cents(price_param.clamp(0, pricing.maximum))
        payment = price_cents.positive? ? charge_for_order!(user, cart_items, price_cents, pickup_slot_at) : StripeCheckout::Payment.free
      end

      order = StripeCheckout::Fulfillment.create_order!(
        menu: @menu, user: user, comments: params[:comments], cart_items: cart_items, payment: payment,
        pickup_slot_at: pickup_slot_at, comped_by: comped_by
      )
      ahoy.track "order_created"
      [ user, order ]
    end

    render_order(@order, @user)

    rescue OrderError => e
      render_validation_failed(e.message)
    rescue ActiveRecord::RecordNotUnique => e
      # the payment_intent.succeeded webhook recorded this payment first
      existing = @payment_intent_id && Order.find_by(stripe_payment_intent_id: @payment_intent_id)
      raise e unless existing
      render_order(existing, existing.user)
  end

  def update
    order = Order.find(params[:id])

    if current_admin_user.blank?
      if order.user_id != current_user&.id
        return render json: { message: "not your order" }, status: :unauthorized
      end
    end

    # Finishing the card payment for an edit after 3D Secure: the money has
    # moved, so the edit is recorded from the payment even if ordering has
    # closed since.
    return record_paid_edit(order) if params[:payment_intent_id].present?

    if current_admin_user.blank?
      # an order placed during service is held to its grace period instead
      # (update_preorder)
      if order.menu.ordering_closed? && !order.service_order?
        return render_ordering_closed
      end
    end

    # A pizza order holds a pickup time and toppings, and may be cancelled
    return update_preorder(order) if order.menu.preorder?

    # emptying the cart cancels the order, and its credits come back
    return cancel_order(order) if params.key?(:cart) && params[:cart].blank?

    existing = order.order_items.group(:item_id, :pickup_day_id).sum(:quantity)
    cart_items = order_item_attrs_for_cart(order.menu, params[:cart], existing: existing)
    reject_closed_pickup_days!(order.menu, cart_items, existing: existing)
    # a holiday order placed with "Apply credits" is split again (inside the
    # transaction, where the balance is read under the lock)
    reapply_credits = order.menu.holiday? && order.applied_credits?
    reject_adding_to_paid_order!(order, cart_items) unless reapply_credits

    Order.transaction do
      card_items = nil
      if reapply_credits
        lock_member_menu!(order.user_id, order.menu_id)
        order.lock!
        cart_items, card_items = reapply_holiday_credits!(order, cart_items)
      end
      enforce_item_limits!(order.menu, cart_items, order: order)
      # after every check, so a refused edit never charges the card. If a
      # write below fails anyway, the payment_intent.succeeded webhook records
      # the edit from the payment (StripeCheckout::Fulfillment).
      payment = charge_for_edit!(order, cart_items, card_items) if card_items
      order.update!(params.permit(:comments).to_h.merge(payment&.record_attrs || {}))
      order.order_items.destroy_all
      cart_items.each { |attrs| order.order_items.create!(attrs) }
      StripeCheckout::Fulfillment.link_payment_after_commit(order) if payment

      # send confirmation email
      ConfirmationMailer.with(order: order).order_email.deliver_later
      logger.info "[ConfirmationMailer] enqueued order_email source=order_update order_id=#{order.id} user_id=#{order.user_id}"

      ahoy.track "order_updated"
    end

    render_order(order, current_user)

    rescue OrderError => e
      render_validation_failed(e.message)
  end

  private

  # Editing or cancelling a pizza order (#489). A member may change their own
  # order until its pickup day closes (admins any time): move it to another
  # time or night, change pies, toppings and the note. A credit order is
  # repriced in credits; a card order may change as long as its total doesn't
  # go up (reject_adding_to_paid_order!). An empty cart cancels a credit
  # order (its credits come back on their own: balances are derived). A card
  # order isn't cancelled here, since that needs a refund.
  def update_preorder(order)
    @menu = menu = order.menu
    admin = current_admin_user.present?
    card = order.stripe_charge_amount.present?

    current_day = order.order_items.first&.pickup_day
    if !admin && current_day && Time.zone.now > current_day.order_deadline_at && !order.in_service_grace?
      if order.service_order?
        raise OrderError.new("This order could be changed until #{PickupDay.slot_label(order.service_edit_until)}. " \
                             "Email us at #{Setting.shop.email_reply_to}.")
      end
      raise OrderError.new("Ordering for #{current_day.long_name} has closed, so this order can't be changed. " \
                           "Email us at #{Setting.shop.email_reply_to}.")
    end

    return cancel_preorder(order, card:) if params.key?(:cart) && params[:cart].blank?

    cart_items = order_item_attrs_for_cart(
      menu, params[:cart] || [],
      existing: order.order_items.group(:item_id, :pickup_day_id).sum(:quantity)
    )
    raise OrderError.new("Add a pie to your order") if cart_items.empty?

    pickup_slot_at = pickup_slot_for_cart(menu, cart_items, order: order)
    if order.comped?
      # on the house: what's on it can change freely
    elsif card
      reject_adding_to_paid_order!(order, cart_items)
    else
      assign_preorder_credits!(menu, cart_items)
    end

    Order.transaction do
      # the same locks as create, then the order itself
      lock_member_menu!(order.user_id, menu.id)
      order.lock!
      enforce_preorder_limits!(menu, cart_items, pickup_slot_at, order: order)
      enforce_credit_balance!(order.user, cart_items, giving_back: order.credits) unless card

      order.order_items.destroy_all
      order.order_items.reset
      cart_items.each { |attrs| order.order_items.build(attrs) }
      order.assign_attributes(comments: params[:comments].presence, pickup_slot_at: pickup_slot_at)
      # a change to an order placed during service is NEW to the kitchen again
      order.kitchen_seen_at = nil if order.service_order? && !admin
      order.save!

      ConfirmationMailer.with(order: order).order_email.deliver_later
      logger.info "[ConfirmationMailer] enqueued order_email source=order_update order_id=#{order.id} user_id=#{order.user_id}"
      ahoy.track "order_updated"
    end

    render_order(order.reload, current_user)
  end

  # Credits orders only (for a member); the reply is the menu's data with the
  # order gone, and cancelledOrderId set.
  def cancel_preorder(order, card:)
    if card && !order.comped? && current_admin_user.blank?
      raise OrderError.new("To cancel a card order, email us at #{Setting.shop.email_reply_to}.")
    end

    Order.transaction do
      order.lock!
      order.destroy!
    end
    ahoy.track "order_cancelled"
    logger.info "[orders] cancelled pre-order order_id=#{order.id} user_id=#{order.user_id}"

    @cancelled_order_id = order.id
    render "preorders/show", formats: [ :json ]
  end

  # A member empties their cart and hits "Cancel order": the order goes away
  # and the credits it used come back (the balance is counted from orders).
  # A card order needs a refund, so it stays an email to us, and a day whose
  # ordering has closed is already being baked. Admins may cancel anything.
  def cancel_order(order)
    if current_admin_user.blank?
      if order.stripe_charge_amount.present?
        raise OrderError.new("To cancel a card order, email us at #{Setting.shop.email_reply_to}.")
      end

      closed_day = order.order_items.includes(:pickup_day).filter_map(&:pickup_day).uniq
                        .find { |day| Time.zone.now > day.order_deadline_at }
      if closed_day
        raise OrderError.new("Ordering for #{closed_day.long_name} has closed, so this order can't be cancelled. " \
                             "Email us at #{Setting.shop.email_reply_to}.")
      end
    end

    Order.transaction do
      order.lock!
      order.destroy!
    end
    ahoy.track "order_cancelled"
    logger.info "[orders] cancelled order order_id=#{order.id} user_id=#{order.user_id} menu_id=#{order.menu_id}"

    render_current_order(nil, (order.user if order.user == current_user))
  rescue OrderError => e
    render_validation_failed(e.message)
  end

  # Serializes order changes per member and menu. Advisory locks are
  # cluster-wide; creation_lock_key keeps parallel test databases apart.
  def lock_member_menu!(user_id, menu_id)
    lock_key = Order.creation_lock_key(user_id: user_id, menu_id: menu_id)
    ActiveRecord::Base.connection.execute(
      ActiveRecord::Base.sanitize_sql_array([ "SELECT pg_advisory_xact_lock(?)", lock_key ])
    )
  end

  # Editing an order swaps its items and never charges a card, so a
  # marketplace order (paid by card, or a $0 pay-what-you-can order) can only
  # be edited to a cart that costs the same or less than what it held when it
  # was paid for. Lines already on the order (the same item, with the same
  # toppings on a pizza) are priced as they were then, so a later price rise
  # doesn't block moving them to another day or time; they keep that price on
  # the order too. A pizza order is held to what was charged, a bread order to
  # what its items cost (pay what you can may have charged less). One rule for
  # bread, holiday and pizza; admins are the bakery, and settle any
  # difference themselves.
  def reject_adding_to_paid_order!(order, cart_items)
    return if order.stripe_charge_amount.nil?

    paid_prices = order.order_items.includes(:order_item_modifiers).to_h do |oi|
      [ [ oi.item_id, oi.order_item_modifiers.map(&:modifier_id).sort ], oi.price ]
    end
    item_prices = Item.where(id: cart_items.map { |attrs| attrs[:item_id] }).pluck(:id, :price).to_h
    modifier_prices = Modifier.where(id: cart_items.flat_map { |attrs| Array(attrs[:modifier_ids]) }).pluck(:id, :price).to_h
    new_total = cart_items.sum(BigDecimal("0")) do |attrs|
      modifier_ids = Array(attrs[:modifier_ids]).map(&:to_i).sort
      paid = paid_prices[[ attrs[:item_id].to_i, modifier_ids ]]
      attrs[:price] = paid if paid && order.menu.preorder?
      unit = paid || (item_prices[attrs[:item_id].to_i].to_d + modifier_ids.sum(BigDecimal("0")) { |id| modifier_prices[id].to_d })
      unit * attrs[:quantity].to_i
    end
    return if current_admin_user.present?

    if order.menu.preorder?
      return if new_total <= order.stripe_charge_amount
      raise OrderError.new(
        "This would cost more than you paid. Email us at #{Setting.shop.email_reply_to} to add to a card order."
      )
    end
    return if new_total <= order.retail_price

    raise OrderError.new(
      "This order has already been paid for, so we can't add to it here. " \
      "Please email us at #{Setting.shop.email_reply_to} and we'll sort it out."
    )
  end

  # A real paid marketplace order results in a Stripe charge (price > 0 with a
  # card payment). A guest's $0 or card-less order for an existing member's
  # email must not be placed in that member's name.
  def paid_marketplace_order?
    price_param.positive? && params[:confirmation_token_id].present?
  end

  # The 3D Secure leg: record the order the verified payment paid for. The
  # payment must be for the email checking out (or the signed-in member).
  def record_paid_order
    requester_email = (params[:email].presence || current_user&.email).to_s.strip.downcase
    intent = StripeCheckout.paid_intent!(params[:payment_intent_id], kind: "order") do |metadata|
      requester_email.present? && metadata["email"] == requester_email
    end
    order = StripeCheckout::Fulfillment.record!(intent, source: "order_create")
    raise StripeCheckout::PaymentError, StripeCheckout::REJECTED_MESSAGE unless order

    ahoy.track "order_created" if order.previously_new_record?
    render_order(order, order.user)
  end

  # Charges the card for a marketplace or holiday order (or verifies the
  # payment the browser just authenticated). Everything the
  # payment_intent.succeeded webhook needs to place the order goes in the
  # metadata, in case the browser never comes back.
  #
  # order_id: the order an edit is adding to (charge_for_edit!), so the
  # payment is recorded on it instead of as a new order.
  def charge_for_order!(user, cart_items, price_cents, pickup_slot_at = nil, order_id: nil)
    item_list = Order.new(menu: @menu).tap { |o| cart_items.each { |attrs| o.order_items.build(attrs) } }.item_list
    checkout = StripeCheckout.new(
      kind: "order",
      amount_cents: price_cents,
      email: user.email,
      description: "#{@menu.name} - #{item_list}#{' (added to an order)' if order_id}",
      purchase: { menu_id: @menu.id, cart: StripeCheckout.encode_cart(cart_items),
                  pickup_slot_at: pickup_slot_at&.iso8601, order_id: order_id }.compact,
      metadata: {
        # a guest created by this request rolls back if 3D Secure is needed,
        # so only an existing account is recorded by id
        user_id: (user.id unless user.previously_new_record?),
        first_name: user.first_name,
        last_name: user.last_name,
        phone: user.phone,
        mailing_list: user.mailing_list?,
        # capped so the metadata stays within Stripe's key limit; the order
        # itself keeps the full comment
        comments: params[:comments].to_s.truncate(COMMENTS_METADATA_LIMIT).presence
      }
    )
    checkout.charge!(params[:confirmation_token_id]).tap do |payment|
      @payment_intent_id = payment.payment_intent_id
    end
  end

  COMMENTS_METADATA_LIMIT = 1_500

  # Place order in the correct response slot (regular vs holiday). The
  # account (its hashid signs you in, and its credit balance) is only shown
  # to its owner: the signed-in member, or a guest this request created. A
  # guest paying with an existing member's email just gets their order.
  def render_order(order, user)
    if order.menu.preorder?
      @menu = order.menu
      @placed_order = order
      return render "preorders/show", formats: [ :json ]
    end

    if order.menu.holiday?
      @holiday_order = order
      @order = nil
    else
      @order = order
    end
    @user = (user if user == current_user || user&.previously_new_record?)
    render_current_order(nil, @user)
  end

  # A card-paid order must cover its fixed-price items (#412). A guest
  # checking out by email always pays by card, and so does every pre-order
  # (#449), so leaving the price off counts as $0 rather than skipping the
  # check.
  def enforce_minimum_price!(pricing)
    return unless params[:price].present? || params.include?(:email) || @menu.preorder?

    if pricing.below_minimum?(price_param)
      raise OrderError.new(pricing.minimum_message)
    end
  end

  # Turns the submitted cart into order item attributes, rejecting any line the
  # menu doesn't offer (#341). The item must be on the menu and offered on the
  # chosen pickup day (menu_item_pickup_days), which must belong to this menu.
  # Pay it forward isn't a menu item, so it only needs one of the menu's days.
  #
  # `existing` maps [item_id, pickup_day_id] pairs already on the order being
  # edited to how many of them it holds. They're let through so a bakery
  # trimming the menu after people have ordered doesn't lock those members out
  # of editing their order. A pizza switched off for the night may stay, but
  # only as many pies of it as the order already had.
  def order_item_attrs_for_cart(menu, cart, existing: {})
    pickup_days = menu.pickup_days.to_a
    pickup_day_ids = pickup_days.map(&:id).to_set
    menu_item_ids = menu.menu_items.pluck(:item_id).to_set
    offered = MenuItemPickupDay.joins(:menu_item)
                               .where(menu_items: { menu_id: menu.id })
                               .pluck("menu_items.item_id", :pickup_day_id)
                               .to_set
    # [item_id, modifier_id] pairs a customer may choose (#449)
    allowed_modifiers = MenuItemModifier.joins(:menu_item)
                                        .where(menu_items: { menu_id: menu.id })
                                        .pluck("menu_items.item_id", :modifier_id)
                                        .to_set
    # pizzas switched off for the night (#489)
    switched_off = menu.preorder? ? menu.menu_items.where(available: false).pluck(:item_id).to_set : Set.new
    switched_off_wanted = Hash.new(0)

    # a cart is a list of lines; anything else is a broken or hand-made request
    unless cart.is_a?(Array) && cart.all? { |line| line.is_a?(ActionController::Parameters) || line.is_a?(Hash) }
      raise OrderError.new("We couldn't read your cart. Please refresh the page and try again")
    end

    cart.map do |cart_item_params|
      item_id = cart_item_params[:item_id].to_i
      pickup_day_id = (cart_item_params[:pickup_day_id] || pickup_days.first&.id).to_i
      modifier_ids = Array(cart_item_params[:modifier_ids]).map(&:to_i).uniq.sort
      quantity = cart_quantity(cart_item_params[:quantity])

      # pies already on the order being edited may stay, but no more of them
      if switched_off.include?(item_id)
        key = [ item_id, pickup_day_id ]
        switched_off_wanted[key] += quantity
        if switched_off_wanted[key] > existing.fetch(key, 0)
          raise OrderError.new("#{Item.find(item_id).name} is off the menu tonight. Please remove it")
        end
      end

      modifier_ids.each do |modifier_id|
        next if allowed_modifiers.include?([ item_id, modifier_id ])
        item_name = Item.find_by(id: item_id)&.name || "That item"
        raise OrderError.new("#{item_name} can't have #{Modifier.find_by(id: modifier_id)&.name || 'that topping'}. Please remove it")
      end

      unless existing.include?([ item_id, pickup_day_id ])
        # only looked up when a line is rejected, so valid carts skip the query
        item_name = -> { Item.find_by(id: item_id)&.name || "An item in your cart" }
        if item_id != Item::PAY_IT_FORWARD_ID && !menu_item_ids.include?(item_id)
          raise OrderError.new("#{item_name.call} isn't on this menu. Please remove it from your cart")
        elsif !pickup_day_ids.include?(pickup_day_id)
          raise OrderError.new("#{item_name.call} has a pickup day that isn't part of this menu")
        # every pizza on a pre-order menu is offered on each of its days (#489)
        elsif item_id != Item::PAY_IT_FORWARD_ID && !menu.preorder? && !offered.include?([ item_id, pickup_day_id ])
          day = pickup_days.find { |pd| pd.id == pickup_day_id }.day_str
          raise OrderError.new("#{item_name.call} isn't available for #{day} pickup. Please remove it from your cart")
        end
      end

      {
        item_id: item_id,
        quantity: quantity,
        pickup_day_id: pickup_day_id,
        modifier_ids: modifier_ids
      }
    end
  end

  MAX_LINE_QUANTITY = 99

  # A cart line's quantity: a whole number from 1 to 99 (left off means 1).
  # Every limit, price and credit balance multiplies by it, so a negative one
  # would mint credits and slip under the limits, and a huge one overflows the
  # column.
  def cart_quantity(raw)
    return 1 if raw.blank?

    quantity = raw.is_a?(Integer) ? raw : Integer(raw.to_s.strip, 10, exception: false)
    return quantity if quantity&.between?(1, MAX_LINE_QUANTITY)

    raise OrderError.new("Quantities go from 1 to #{MAX_LINE_QUANTITY}. Please check your cart")
  end

  # Each pickup day of a weekly or holiday menu closes at its own deadline;
  # Menu#ordering_closed? only says the last one has passed. A member may not
  # add, change or take off anything for a day that has closed (it's being
  # baked, and the menu page locks it too), but an edit may carry that day's
  # lines along unchanged. Pay it forward isn't picked up, so it follows the
  # menu's last deadline. Admins aren't held to it. Pizza checks its days in
  # pickup_slot_for_cart.
  def reject_closed_pickup_days!(menu, cart_items, existing: {})
    return if current_admin_user.present?

    now = Time.zone.now
    closed_days = menu.pickup_days.select { |day| now > day.order_deadline_at }
    return if closed_days.empty?

    wanted = cart_items.reject { |attrs| attrs[:item_id] == Item::PAY_IT_FORWARD_ID }
                       .group_by { |attrs| [ attrs[:item_id], attrs[:pickup_day_id] ] }
                       .transform_values { |lines| lines.sum { |attrs| attrs[:quantity] } }
    on_day = ->(counts, day) { counts.select { |(item_id, day_id), n| day_id == day.id && item_id != Item::PAY_IT_FORWARD_ID && n.positive? } }

    closed_day = closed_days.find { |day| on_day.(wanted, day) != on_day.(existing, day) }
    return unless closed_day

    if existing.empty?
      raise OrderError.new("Ordering for #{closed_day.long_name} has closed. Please remove it from your cart")
    end
    raise OrderError.new("Ordering for #{closed_day.long_name} has closed, so what's on it can't be changed. " \
                         "Email us at #{Setting.shop.email_reply_to}.")
  end

  # The pickup time slot a pre-order cart is for (#449), or nil when its
  # pickup day has no slots. Every line must be for the same pickup day.
  # A member may only book a time still open to them (PickupDay#bookable_slot?):
  # never one that has started, and during service only one at least the
  # menu's cutoff away. `order` is the order being edited, which may keep its
  # own time.
  def pickup_slot_for_cart(menu, cart_items, order: nil)
    pickup_day_ids = cart_items.map { |attrs| attrs[:pickup_day_id] }.uniq
    raise OrderError.new("Pick one pickup day for your order") if pickup_day_ids.size > 1

    now = Time.zone.now
    member = current_admin_user.blank?
    pickup_day = menu.pickup_days.find_by(id: pickup_day_ids.first)
    # each pickup day of a multi-day menu closes at its own deadline (#489),
    # unless it's taking orders during service
    if pickup_day && member && now > pickup_day.order_deadline_at && !pickup_day.in_service?(now)
      raise OrderError.new("Ordering for #{pickup_day.long_name} is closed")
    end
    return unless pickup_day&.slotted?

    requested = Time.zone.parse(params[:pickup_slot_at].to_s) if params[:pickup_slot_at].present?
    slot = requested && pickup_day.slot_times.find { |t| t.to_i == requested.to_i }
    raise OrderError.new("Pick a pickup time") unless slot
    if member && !pickup_day.bookable_slot?(slot, now, keep: order&.pickup_slot_at)
      label = PickupDay.slot_label(slot)
      if slot <= now
        raise OrderError.new("#{label} has already started. Please pick a later time")
      end
      raise OrderError.new("#{label} is too soon: during pickup, orders close " \
                           "#{menu.service_cutoff_minutes} minutes before each time. Please pick a later time")
    end
    slot
  rescue ArgumentError
    raise OrderError.new("Pick a pickup time")
  end

  # Pre-order rules (#449), checked inside the order transaction after the
  # rows they count are locked, so a Tuesday-noon rush can't oversell:
  # at most max_per_order items, no more items per slot than it has room for
  # (slot_capacity, less walk-ins; none once the kitchen closes it), and no
  # more of a topping than its stock. Locks go pickup day, then modifiers in
  # id order, the same order every time, so concurrent carts can't deadlock.
  #
  # When editing, `order`'s own pies don't count against its time or its
  # toppings, so keeping your time or a topping that has since hit its limit
  # (or been 86'd) is fine, on as many pies as had it.
  def enforce_preorder_limits!(menu, cart_items, pickup_slot_at, order: nil)
    quantities = cart_items.map { |attrs| attrs[:quantity].to_i }
    total = quantities.sum
    if menu.max_per_order.present? && total > menu.max_per_order
      raise OrderError.new(
        "#{menu.max_per_order} max per order. For more, place another order for the next open pickup time."
      )
    end

    if pickup_slot_at
      pickup_day = PickupDay.lock.find(cart_items.first[:pickup_day_id])
      own = 0
      if order && order.pickup_slot_at.to_i == pickup_slot_at.to_i
        own = order.order_items.select { |oi| oi.pickup_day_id == pickup_day.id }.sum(&:quantity)
      end
      # counts the kitchen's walk-ins and closed times too
      left = pickup_day.room_at(pickup_slot_at, own: own)
      if total > left
        time = PickupDay.slot_label(pickup_slot_at)
        raise OrderError.new(left.zero? ? "#{time} is full. Please pick another time" : "Only #{left} left at #{time}. Please pick another time")
      end
    end

    wanted = Hash.new(0)
    cart_items.each { |attrs| attrs[:modifier_ids].each { |id| wanted[id] += attrs[:quantity].to_i } }
    return if wanted.empty?

    # Every chosen topping is locked, so an 86 can't slip past. Stock counts
    # pizzas on this pickup day ("night") or the whole menu ("week") (#489).
    modifiers = menu.modifiers.unscope(:order).where(id: wanted.keys).order(:id).lock.to_a
    pickup_day_id = cart_items.first[:pickup_day_id]
    # [modifier id, pickup day id] => pies on the order being edited
    own = Hash.new(0)
    order&.order_items&.includes(:order_item_modifiers)&.each do |oi|
      oi.order_item_modifiers.each { |oim| own[[ oim.modifier_id, oi.pickup_day_id ]] += oi.quantity }
    end
    # an 86'd topping may stay on the pies that had it, but go on no more
    unavailable = modifiers.find { |modifier| !modifier.available? && wanted[modifier.id] > own[[ modifier.id, pickup_day_id ]] }
    raise OrderError.new("#{unavailable.name} is out tonight. Please remove it") if unavailable

    limited = modifiers.select(&:limited?)
    return if limited.empty?

    ordered = Modifier.ordered_counts_by_day(menu)
    own.each { |key, n| ordered[key] = ordered.fetch(key, 0) - n }
    limited.each do |modifier|
      left = modifier.remaining(ordered, pickup_day_id)
      next if wanted[modifier.id] <= left
      raise OrderError.new(left.zero? ? "#{modifier.name} is sold out. Please remove it" : "Only #{left} #{modifier.name} left. Please update your order")
    end
  end

  # Pizza on the house: a member with users.free_pizza comps their own order
  def comp_order?
    @menu&.preorder? && params[:pay_with] == "comp"
  end

  # A member paying for a pre-order with credits (#489) rather than a card.
  # Card checkout stays the default.
  def pay_with_credits?
    @menu&.preorder? && params[:pay_with] == "credits"
  end

  # "Apply credits" at holiday checkout: the member's credits pay for the
  # menu's subscriber items, and the card pays for the rest (CreditAllocation).
  # Weekly menus already take credits, and pizza has pay_with.
  def apply_credits?
    @menu&.holiday? && ActiveModel::Type::Boolean.new.cast(params[:apply_credits]) == true
  end

  # Only a signed-in member (or one using their menu-email link) has credits
  # to spend; an email typed at checkout could be anyone's.
  def require_member_for_credits!
    if params.include?(:email) || current_user.blank?
      raise OrderError.new("Sign in to use your credits")
    end
  end

  # Splits the cart between the member's credits and their card, inside the
  # order transaction after the advisory lock, so two orders can't both spend
  # the same credits. The browser showed the member a split
  # (params[:credits_applied]); if their balance changed since, nothing is
  # charged and they're asked to look again. Returns the order's lines (credit
  # lines marked paid_with_credits) and the card payment: nil when credits
  # cover everything, which makes it a plain credit order.
  def apply_holiday_credits!(user, cart_items)
    allocation = CreditAllocation.new(menu: @menu, cart_items: cart_items, balance: user.credits)
    if allocation.credits.zero?
      raise OrderError.new("You don't have credits to use on this order. Uncheck \"Apply credits\" to pay by card")
    end
    if params[:credits_applied].to_i != allocation.credits
      raise OrderError.new(
        "Your credits changed since you opened this page: #{allocation.credits} would be applied now, " \
        "not #{params[:credits_applied].to_i}. Nothing was charged. Please check your order and try again."
      )
    end
    return [ allocation.cart_items, nil ] if allocation.card_items.empty?

    # the card pays for the rest at the price the member chose (pay what you
    # can), at least the rest's fixed-price items
    pricing = OrderPricing.new(menu: @menu, cart_items: allocation.card_items)
    raise OrderError.new(pricing.minimum_message) if pricing.below_minimum?(price_param)

    price_cents = StripeCheckout.to_cents(price_param.clamp(0, pricing.maximum))
    payment = price_cents.positive? ? charge_for_order!(user, allocation.cart_items, price_cents) : StripeCheckout::Payment.free
    [ allocation.cart_items, payment ]
  end

  # Editing a holiday order placed with "Apply credits": the new cart is split
  # again, with the credits the order already holds counting toward the
  # balance, so taking a loaf off gives its credits back. Returns the order's
  # new lines and, when the card has to pay for some of them, those lines.
  #
  # An order paid only with credits may add what credits don't cover (a
  # holiday special, say): the card pays for those lines at their price
  # (charge_for_edit!). An order that already has a card payment keeps the
  # rule for every card order: its card part may cost no more than it did,
  # since a second charge has nowhere to go on the order. Admins settle any
  # difference themselves.
  def reapply_holiday_credits!(order, cart_items)
    allocation = CreditAllocation.new(menu: order.menu, cart_items: cart_items,
                                      balance: order.user.credits + order.credits_used)
    return [ allocation.cart_items, nil ] if current_admin_user.present?

    if order.stripe_charge_amount.nil?
      return [ allocation.cart_items, allocation.card_items.presence ]
    end

    # card lines already on the order keep the price they were paid at
    paid_prices = order.order_items.reject(&:paid_with_credits).to_h { |oi| [ oi.item_id, oi.price ] }
    item_prices = Item.where(id: allocation.card_items.map { |attrs| attrs[:item_id] }).pluck(:id, :price).to_h
    card_total = allocation.card_items.sum(BigDecimal("0")) do |attrs|
      item_id = attrs[:item_id].to_i
      (paid_prices[item_id] || item_prices[item_id].to_d) * attrs[:quantity].to_i
    end
    if card_total > order.card_retail_price
      raise OrderError.new(
        "This would put more on your card than you paid. Take something off, or email us at " \
        "#{Setting.shop.email_reply_to} to add to your order."
      )
    end
    [ allocation.cart_items, nil ]
  end

  # Charges the card for the lines an edit added that the member's credits
  # don't cover, at their price. The browser showed the member that amount
  # (params[:card_amount]); if it no longer matches, nothing is charged and
  # they're asked to look again. The payment's metadata names the order, so
  # 3D Secure (record_paid_edit) and the webhook update it rather than place
  # a new one.
  def charge_for_edit!(order, cart_items, card_items)
    @menu = order.menu
    amount = OrderPricing.new(menu: @menu, cart_items: card_items).lines.sum(BigDecimal("0"), &:subtotal)
    if params[:confirmation_token_id].blank?
      names = Item.where(id: card_items.map { |attrs| attrs[:item_id] }).pluck(:name).uniq
      raise OrderError.new(
        "Your credits don't cover #{names.to_sentence}. Pay #{helpers.number_to_currency(amount)} by card to add " \
        "#{names.one? ? 'it' : 'them'}, or take #{names.one? ? 'it' : 'them'} off."
      )
    end
    if StripeCheckout.to_cents(params[:card_amount]) != StripeCheckout.to_cents(amount)
      raise OrderError.new(
        "Your changes now come to #{helpers.number_to_currency(amount)} on your card, not " \
        "#{helpers.number_to_currency(params[:card_amount].to_d)}. Nothing was charged. Please check your order and try again."
      )
    end

    charge_for_order!(order.user, cart_items, StripeCheckout.to_cents(amount), order_id: order.id)
  end

  # The 3D Secure leg of an edit that charged the card: record the edit the
  # verified payment paid for. The payment must be for this order.
  def record_paid_edit(order)
    intent = StripeCheckout.paid_intent!(params[:payment_intent_id], kind: "order") do |metadata|
      metadata["purchase_order_id"] == order.id.to_s
    end
    recorded = StripeCheckout::Fulfillment.record!(intent, source: "order_update")
    raise StripeCheckout::PaymentError, StripeCheckout::REJECTED_MESSAGE unless recorded

    render_order(recorded, current_user)
  end

  # Prices each pie in credits (OrderPricing.preorder_credits) onto its order
  # item, where the balance query and ledger read it. Only a signed-in member
  # (or one using their menu-email link) has credits to spend.
  def assign_preorder_credits!(menu, cart_items)
    if params.include?(:email) || current_user.blank?
      raise OrderError.new("Sign in to pay with credits")
    end

    items = Item.where(id: cart_items.map { |attrs| attrs[:item_id] }).index_by(&:id)
    modifiers = menu.modifiers.where(id: cart_items.flat_map { |attrs| attrs[:modifier_ids] }).index_by(&:id)
    cart_items.each do |attrs|
      item = items.fetch(attrs[:item_id])
      credits = OrderPricing.preorder_credits(item, attrs[:modifier_ids].filter_map { |id| modifiers[id] })
      raise OrderError.new("#{item.name} can't be paid for with credits. Please pay by card") unless credits
      attrs[:credits] = credits
    end
  end

  # Checked inside the order transaction, after the advisory lock on this
  # member and menu, so two pizza orders can't both spend the same credits.
  # When editing, giving_back is the credits the order already holds: they
  # count toward the balance, so the new total must fit balance + old total.
  def enforce_credit_balance!(user, cart_items, giving_back: 0)
    needed = cart_items.sum { |attrs| attrs[:credits] * attrs[:quantity].to_i }
    balance = user.credits + giving_back
    return if needed <= balance

    if giving_back.positive?
      raise OrderError.new(
        "These changes take #{needed} credits and you have #{balance}, counting the #{giving_back} " \
        "this order already holds. Buy more credits, or change less."
      )
    end
    raise OrderError.new(
      "This order takes #{needed} credits and you have #{balance}. Pay by card instead, or buy more credits."
    )
  end

  # Ezra calls if something's wrong with a pizza, so a pre-order needs a
  # phone number. A returning customer's number is kept on their account.
  def require_phone!(user)
    phone = params[:phone].to_s.strip
    user.update!(phone: phone) if user.phone.blank? && phone.present?
    raise OrderError.new("Add a phone number so we can reach you about your order") if user.phone.blank?
  end

  def render_not_open_yet
    render_validation_failed("Orders open when this week's menu goes out")
  end

  # Rejects a cart that would push an item past its limit for a pickup day
  # (#410). The limited menu_item_pickup_days rows are locked (in id order, so
  # concurrent carts can't deadlock) before counting what's already ordered, so
  # two simultaneous orders can't both take the last one. nil is unlimited and
  # 0 is sold out; pay it forward isn't a menu item, so it has no limit.
  #
  # When editing, `order` isn't counted against the limit, and a line can keep
  # or lower the quantity it already had even if the item has since sold out
  # (limits are often dropped to 0 after people have ordered).
  def enforce_item_limits!(menu, cart_items, order: nil)
    requested = cart_items.reject { |attrs| attrs[:item_id] == Item::PAY_IT_FORWARD_ID }
                          .group_by { |attrs| [ attrs[:item_id], attrs[:pickup_day_id] ] }
                          .transform_values { |lines| lines.sum { |attrs| attrs[:quantity].to_i } }
    return if requested.empty?

    enforce_item_stock!(requested, order: order)
    weekly_item_ids = enforce_weekly_item_limits!(menu, requested, order: order)
    requested = requested.reject { |(item_id, _), _| item_id.in?(weekly_item_ids) }
    return if requested.empty?

    limits = MenuItemPickupDay.joins(:menu_item)
                              .where(menu_items: { menu_id: menu.id, item_id: requested.keys.map(&:first) },
                                     pickup_day_id: requested.keys.map(&:last))
                              .where.not(limit: nil)
                              .order(:id)
                              .lock("FOR UPDATE OF menu_item_pickup_days")
                              .pluck("menu_items.item_id", :pickup_day_id, :limit)
                              .to_h { |item_id, pickup_day_id, limit| [ [ item_id, pickup_day_id ], limit ] }
                              .slice(*requested.keys)
    return if limits.empty?

    ordered = menu.item_counts
    previous = order ? order.order_items.group(:item_id, :pickup_day_id).sum(:quantity) : {}

    limits.each do |(item_id, pickup_day_id), limit|
      quantity = requested[[ item_id, pickup_day_id ]]
      already_had = previous.fetch([ item_id, pickup_day_id ], 0)
      next if quantity <= already_had

      ordered_by_others = ordered.dig(item_id, pickup_day_id).to_i - already_had
      next if ordered_by_others + quantity <= limit

      left = [ limit - ordered_by_others, 0 ].max
      name = Item.find(item_id).name
      day = menu.pickup_days.find(pickup_day_id).day_str
      if left.zero?
        raise OrderError.new("#{name} is sold out for #{day}. Please remove it from your cart")
      end
      raise OrderError.new("Only #{left} #{name} left for #{day}. Please update your cart")
    end
  end

  # An item's stock (items.stock) is shared by every menu it's on: the cart's
  # quantity across all days counts against what's left since the stock was
  # counted, after shop sales. Locks the items rows first, like the menu limits below, so two orders
  # can't both take the last one. An edit doesn't count against itself.
  def enforce_item_stock!(requested, order: nil)
    item_ids = requested.keys.map(&:first).uniq
    items = Item.unscoped.where(id: item_ids).where.not(stock: nil).order(:id).lock("FOR UPDATE").to_a
    return if items.empty?

    sold = Item.sold_since_stocked(items)
    items.each do |item|
      quantity = requested.sum { |(id, _), n| id == item.id ? n : 0 }
      already_had = order ? order.order_items.where(item_id: item.id, created_at: item.stock_counted_from..).sum(:quantity) : 0
      next if quantity <= already_had

      left = [ item.stock - item.stock_sold_in_shop - (sold.fetch(item.id, 0) - already_had), 0 ].max
      next if quantity <= left

      raise OrderError.new("#{item.name} is sold out. Please remove it from your cart") if left.zero?
      raise OrderError.new("Only #{left} #{item.name} left. Please update your cart")
    end
  end

  # Items limited per week (menu_items.limit_type "week"): the cart's quantity
  # across every pickup day counts against one weekly_limit, after what's
  # already ordered all week. Locks the menu_items rows like the per-day check.
  # Returns the ids of every weekly item in the cart (limited or not), which the
  # per-day check then skips: their per-day limits don't apply while weekly.
  def enforce_weekly_item_limits!(menu, requested, order: nil)
    item_ids = requested.keys.map(&:first).uniq
    weekly = MenuItem.where(menu_id: menu.id, item_id: item_ids, limit_type: "week")
                     .order(:id)
                     .lock("FOR UPDATE")
                     .pluck(:item_id, :weekly_limit)
                     .to_h
    return [] if weekly.empty?

    ordered = menu.item_counts
    previous = order ? order.order_items.group(:item_id).sum(:quantity) : {}

    weekly.each do |item_id, limit|
      next if limit.nil?

      quantity = requested.sum { |(id, _), n| id == item_id ? n : 0 }
      already_had = previous.fetch(item_id, 0)
      next if quantity <= already_had

      ordered_by_others = (ordered[item_id] || {}).values.sum.to_i - already_had
      next if ordered_by_others + quantity <= limit

      left = [ limit - ordered_by_others, 0 ].max
      name = Item.find(item_id).name
      raise OrderError.new("#{name} is sold out this week. Please remove it from your cart") if left.zero?
      raise OrderError.new("Only #{left} #{name} left this week. Please update your cart")
    end

    weekly.keys
  end

  def render_ordering_closed
    render_validation_failed("ordering for this menu is closed")
  end

  def render_validation_failed(message)
    render json: { message: message }, status: :unprocessable_content
  end
end
