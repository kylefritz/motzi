# Lookups only tests need; the app itself never asks these questions.
module ModelHelpers
  # The member's subscriber order on the current menu, if any
  def current_order_of(user)
    user.order_for_menu(Menu.current)
  end

  # The first order deadline across the menu's pickup days
  def earliest_deadline(menu)
    menu.pickup_days.minimum(:order_deadline_at)
  end
end
