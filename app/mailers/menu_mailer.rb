class MenuMailer < ApplicationMailer
  track extra: -> { { menu_id: params[:menu].id } }
  track open: true, click: true

  def weekly_menu_email
    @menu = params[:menu]
    @user = params[:user]
    # pizza night that week (#449), shown as its own block
    # (left out until launch: Setting.preorders_public)
    @preorder = Menu.preorder_for_week(@menu.pickup_week_id || @menu.week_id) if @menu.regular? && Setting.preorders_public?
    # A pizza menu sent on its own (a week with no bread menu) is a pizza-only
    # email: its note, pies and nights, and a link to the Pizza tab.
    if @menu.preorder?
      @note = @menu.subscriber_note.presence || @menu.menu_note
      @note_html = @menu.subscriber_note.present? ? @menu.subscriber_note_html : @menu.menu_note_html
    end

    mail(to: %("#{@user.name}" <#{@user.email}>),
         cc: @user.additional_email,
         subject: "#{Setting.shop.name} - #{@menu.name}") do |format|
      format.text
      format.mjml
    end
  end
end
