# Comp an order (on the house) from the kitchen: for a customer already on
# the site (search by name, email or phone) or a new one, with or without an
# email. PizzaComp does the work; Accounting leaves comps out of the payout.
# A customer comped without an email can be given one later (add_email),
# which moves their orders to that member's account.
class Pizza::CompsController < Pizza::BaseController
  before_action :load_menu, only: [ :new, :create ]

  SEARCH_LIMIT = 8

  def new
    @query = params[:q].to_s.strip
    @customer = User.find_by(id: params[:user_id]) if params[:user_id].present?
    @matches = @customer || @query.length < 2 ? [] : search(@query)
    @days = @menu.pickup_days.to_a
    @day = @days.find { |d| d.id == params[:day_id].to_i } || PizzaKitchen.default_day_in(@menu) || @days.first
    @menu_items = @menu.sorted_menu_items(includes: :item)
    @modifiers = @menu.modifiers.to_a
  end

  def create
    day_id, slot_at = params[:slot].to_s.split("@", 2)
    # one transaction: a new customer isn't kept if their order fails
    customer, order = Order.transaction do
      who = PizzaComp.customer_for!(**customer_params)
      [ who, PizzaComp.place!(menu: @menu, customer: who, comped_by: current_user,
                              pickup_day_id: day_id, pickup_slot_at: slot_at,
                              pies: pies_params, comments: params[:comments]) ]
    end
    logger.info "[pizza] comped order_id=#{order.id} user_id=#{customer.id} by=#{current_user.id}"
    pies = order.order_items.sum(&:quantity)
    note = customer.no_email? ? " No email on file, so nothing was sent." : " We emailed #{customer.first_name.presence || 'them'} the details."
    redirect_to pizza_kitchen_tonight_path(day: order.order_items.first&.pickup_day_id, anchor: "order-#{order.id}"),
                notice: "Comped #{pies} #{"pie".pluralize(pies)} " \
                        "for #{PizzaKitchen.short_name(customer)}.#{note}",
                status: :see_other
  rescue PizzaComp::Error, ActiveRecord::RecordInvalid => e
    redirect_to new_pizza_kitchen_week_comp_path(@menu, user_id: params[:user_id].presence, day_id: day_id),
                alert: "Couldn't comp that order: #{e.message}", status: :see_other
  end

  # A customer comped without an email gives one: their orders go to it
  def add_email
    order = Order.joins(:menu).where(menus: { menu_type: "preorder" }).find(params[:id])
    day_id = params[:day_id].presence || order.order_items.first&.pickup_day_id
    back = pizza_kitchen_tonight_path(day: day_id, anchor: "order-#{order.id}")
    customer = order.user
    unless customer.no_email?
      return redirect_to(back, alert: "#{PizzaKitchen.short_name(customer)} already has an email.", status: :see_other)
    end

    email = params[:email].to_s.strip.downcase
    unless email.match?(Devise.email_regexp) && !User.no_email_address?(email)
      return redirect_to(back, alert: "That email doesn't look right.", status: :see_other)
    end

    count = customer.orders.count
    member = customer.claim_email!(email)
    logger.info "[pizza] no-email customer user_id=#{customer.id} now user_id=#{member.id} (#{count} orders)"
    merged = member.id != customer.id
    redirect_to back, status: :see_other,
                      notice: "#{PizzaKitchen.short_name(member)}'s #{'order'.pluralize(count)} " \
                              "#{merged ? 'moved to their Motzi account' : 'now have their email'}."
  end

  private

  def customer_params
    return { user_id: params[:user_id] } if params[:user_id].present?

    params.permit(:first_name, :last_name, :email, :phone).to_h.symbolize_keys
  end

  # pies[0][item_id], pies[0][modifier_ids][] ...
  def pies_params
    # numbered keys ("0", "1", ...) are permitted like fields_for rows
    params.permit(pies: [ :item_id, { modifier_ids: [] } ]).to_h.fetch("pies", {}).values.map do |pie|
      { item_id: pie["item_id"], modifier_ids: Array(pie["modifier_ids"]) }
    end
  end

  # Customers by name, email or phone (digits), newest accounts last
  def search(query)
    like = "%#{User.sanitize_sql_like(query.downcase)}%"
    scope = User.where("LOWER(first_name || ' ' || COALESCE(last_name, '')) LIKE :q OR LOWER(email) LIKE :q", q: like)
    digits = User.phone_digits(query)
    if digits.length >= 4
      scope = scope.or(User.where("regexp_replace(COALESCE(phone, ''), '\\D', '', 'g') LIKE ?", "%#{digits}%"))
    end
    scope.where.not(id: User::SYSTEM_ID).limit(SEARCH_LIMIT).to_a
  end
end
