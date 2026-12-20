# Filling pickup times by hand, from the Orders tab: mark a place as sold to a
# walk-in, and close times to online orders (or open them again). Neither is
# an order, so Accounting, labels and emails never see them; orders already at
# a time stay as they are.
class Pizza::SlotsController < Pizza::BaseController
  before_action :load_day

  def add_walk_in
    slot = requested_slot or return back(alert: "Pick one of the night's pickup times.")
    if @day.add_walk_in!(slot)
      log "walk-in added", slot
      back(slot: slot, notice: "Marked a walk-in at #{time(slot)}.")
    else
      back(slot: slot, alert: "#{time(slot)} has no open places.")
    end
  end

  def remove_walk_in
    slot = requested_slot or return back(alert: "Pick one of the night's pickup times.")
    if @day.remove_walk_in!(slot)
      log "walk-in removed", slot
      back(slot: slot, notice: "Took a walk-in off #{time(slot)}.")
    else
      back(slot: slot, alert: "#{time(slot)} has no walk-ins.")
    end
  end

  # One time, or with and_later=1 that time and every one after it
  def close
    slot = requested_slot or return back(alert: "Pick one of the night's pickup times.")
    times = params[:and_later] == "1" ? @day.slot_times.select { |t| t >= slot } : [ slot ]
    @day.close_slots!(times)
    log "closed #{times.size}", slot
    back(slot: slot, notice: "Closed #{time(slot)}#{' and later' if times.many?} to online orders. Orders already booked stay.")
  end

  # One time, or with all=1 every closed time of the night
  def open
    if params[:all] == "1"
      @day.open_slots!(@day.slot_times)
      log "opened all"
      return back(notice: "Every time is open again.")
    end

    slot = requested_slot or return back(alert: "Pick one of the night's pickup times.")
    @day.open_slots!([ slot ])
    log "opened", slot
    back(slot: slot, notice: "#{time(slot)} is open again.")
  end

  private

  def load_day
    @day = PickupDay.joins(:menu).where(menus: { menu_type: "preorder" }).find(params[:day_id])
  end

  def requested_slot
    @day.slot_at(params[:at])
  end

  def time(slot)
    PizzaKitchen.short_time(slot)
  end

  def back(slot: nil, **flash)
    redirect_to pizza_kitchen_tonight_path(day: @day.id, anchor: slot ? "slot-#{slot.to_i}" : "walk-ins"),
                **flash, status: :see_other
  end

  def log(what, slot = nil)
    logger.info "[pizza] slots #{what} day_id=#{@day.id} at=#{slot&.iso8601} by=#{current_user.id}"
  end
end
