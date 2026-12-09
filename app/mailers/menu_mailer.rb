class MenuMailer < ApplicationMailer
  track extra: -> { { menu_id: params[:menu].id } }
  track open: true, click: true

  def weekly_menu_email
    @menu = params[:menu]
    @user = params[:user]
    # pizza night that week (#449), shown as its own block
    # (left out until launch: Setting.preorders_public)
    @preorder = Menu.preorder_for_week(@menu.pickup_week_id || @menu.week_id) if @menu.regular? && Setting.preorders_public?

    mail(to: %("#{@user.name}" <#{@user.email}>),
         cc: @user.additional_email,
         subject: "#{Setting.shop.name} - #{@menu.name}") do |format|
      format.text
      format.mjml
    end
  end
end
