# This week (#489): the week card, Copy last week, nights, pizzas and
# toppings. /admin/pizza shows the week Ezra is working on.
class Pizza::WeeksController < Pizza::BaseController
  before_action :load_menu, only: [ :show, :copy_last_week, :send_menu, :update_note, :update_service ]
  before_action :forbid_unless_admin!, only: :send_menu

  def index
    menu = PizzaKitchen.default_menu
    return redirect_to new_pizza_kitchen_week_path unless menu

    @menu = menu
    render_week
  end

  def show
    render_week
  end

  def new
    newest = PizzaKitchen.menus_newest_first.first
    @new_menu = Menu.new(menu_type: "preorder", week_id: PizzaKitchen.next_week_id,
                         name: newest&.name.presence || "Pizza Mazone")
    load_week_options
  end

  def create
    @new_menu = Menu.new(menu_type: "preorder", name: params.dig(:week, :name).to_s.strip.presence || "Pizza Mazone",
                         week_id: params.dig(:week, :week_id).to_s.strip.downcase)
    if !@new_menu.week_id.match?(/\A\d{2}w\d{2}\z/)
      @new_menu.errors.add(:week_id, "should look like 26w51")
      load_week_options
      render :new, status: :unprocessable_content
    elsif @new_menu.save
      redirect_to pizza_kitchen_week_path(@new_menu), notice: "#{PizzaKitchen.week_label(@new_menu)} is ready to fill in."
    else
      load_week_options
      render :new, status: :unprocessable_content
    end
  end

  def copy_last_week
    previous = PizzaKitchen.copy_last_week!(@menu)
    redirect_to pizza_kitchen_week_path(@menu), notice: "Copied #{PizzaKitchen.week_label(previous).sub('Week of ', 'the week of ')}. Check the nights and prices."
  rescue PizzaKitchen::CopyError => e
    redirect_to pizza_kitchen_week_path(@menu), alert: e.message
  end

  # The week's note for customers (menus.menu_note, Markdown), shown under the
  # banner on the Pizza tab. Copy last week brings it along.
  def update_note
    @menu.update!(menu_note: params[:menu_note].to_s.strip.presence)
    redirect_to pizza_kitchen_week_path(@menu, anchor: "note"), status: :see_other,
                notice: @menu.menu_note ? "Saved the note. Customers see it on the Pizza tab." : "Note removed."
  end

  # Ordering during service (Ezra's ask): after a night's deadline, members
  # may still book a time at least `service_cutoff_minutes` out while the
  # switch is on, and change an order placed then for
  # `service_grace_minutes`. The note shows on the Pizza tab meanwhile.
  def update_service
    attrs = params.require(:service).permit(:service_orders, :service_grace_minutes, :service_cutoff_minutes, :service_note)
    attrs[:service_note] = attrs[:service_note].to_s.strip if attrs.key?(:service_note)
    if @menu.update(attrs)
      redirect_to pizza_kitchen_week_path(@menu, anchor: "service"), status: :see_other,
                  notice: @menu.service_orders? ? "Saved. Customers can order during pickup." : "Saved. Orders close at each night's deadline."
    else
      redirect_to pizza_kitchen_week_path(@menu, anchor: "service"), status: :see_other,
                  alert: @menu.errors.full_messages.to_sentence
    end
  end

  # In a week with no bread menu, an admin emails the pizza menu to
  # subscribers, which opens it (Menu#publish_to_subscribers!).
  def send_menu
    num_emails = @menu.publish_to_subscribers!
    @menu.record_publish!(num_emails, by: current_user)
    redirect_to pizza_kitchen_week_path(@menu), status: :see_other,
                notice: "Emailed to #{num_emails} subscribers. Pizza is live."
  rescue Menu::PublishError => e
    redirect_to pizza_kitchen_week_path(@menu), status: :see_other, alert: e.message
  end

  private

  # Sending to every subscriber is the baker's call: admins only.
  # The week picker's choices: this week through 12 weeks out. Weeks that
  # already have a pizza week can't be picked. Starts on @new_menu's week when
  # that's free and in range, else the first free week.
  def load_week_options
    week_ids = WeekPicker.week_ids(count: 13)
    taken = Menu.unscoped.preorder.where(week_id: week_ids).pluck(:week_id).to_set
    @week_options = week_ids.map do |w|
      WeekPicker.option(w, disabled: taken.include?(w), note: ("pizza week" if taken.include?(w)),
                           reason: ("Already has a pizza week" if taken.include?(w)))
    end
    free = week_ids.reject { |w| taken.include?(w) }
    @selected_week_id = free.include?(@new_menu.week_id) ? @new_menu.week_id : free.first
  end

  def render_week
    @status = PizzaKitchen.status(@menu)
    @own_email = @menu.emails_on_its_own?
    @previous = PizzaKitchen.previous_menu(@menu)
    @days = @menu.pickup_days.to_a
    @menu_items = @menu.sorted_menu_items(includes: { item: { image_attachment: :blob } })
    @modifiers = @menu.modifiers.includes(menu_items: :item).to_a
    @ordered_by_day = Modifier.ordered_counts_by_day(@menu)
    render :show
  end
end
