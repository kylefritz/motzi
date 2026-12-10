class MenuMailerPreview < ApplicationMailerPreview
  def weekly_menu_email
    user = User.last
    return missing("No current users found.") unless user

    menu = Menu.current
    return missing("No current menu found.") unless menu

    MenuMailer.with(menu: menu, user: user).weekly_menu_email
  end

  # The pizza-only email an admin sends in a week with no bread menu.
  def pizza_menu_email
    user = User.last
    return missing("No current users found.") unless user

    menu = Menu.unscoped.preorder.order(Arel.sql("LOWER(week_id) DESC")).first
    return missing("No pizza menu found.") unless menu

    MenuMailer.with(menu: menu, user: user).weekly_menu_email
  end
end
