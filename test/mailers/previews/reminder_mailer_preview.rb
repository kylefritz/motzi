# Preview all emails at http://localhost:3000/rails/mailers/reminder_mailer
class ReminderMailerPreview < ApplicationMailerPreview
  def day_of_email
    user = User.last
    return missing("Need a User.") unless user

    menu = Menu.current
    return missing("Need a Menu.") unless menu

    order = Order.last
    return missing("Need an Order.") unless order

    # the order's own member and first pickup day, so "Can't make it today?"
    # shows when that day has a next one (#608)
    ReminderMailer.with(menu: order.menu, user: order.user, pickup_day: order.order_items.first&.pickup_day,
                        order_items: order.order_items).day_of_email
  end

  def credit_balance_email
    user = User.last
    return missing("Need a User.") unless user

    ReminderMailer.with(user: user).credit_balance_email
  end

  def havent_ordered_email
    user = User.last
    return missing("Need a User.") unless user

    menu = Menu.current
    return missing("Need a Menu.") unless menu

    ReminderMailer.with(menu: menu, user: user).havent_ordered_email
  end
end
