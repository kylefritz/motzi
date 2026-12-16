class ReminderMailer < ApplicationMailer
  track extra: -> { { menu: params[:menu], pickup_day: params[:pickup_day], job_id: params[:job_id], job_name: params[:job_name] } }
  track open: true, click: true

  def day_of_email
    @menu = params[:menu]
    @user = params[:user]
    @order_items = params[:order_items]

    # "Can't make it today?" (#608): a link to move the pickup to the next
    # day, unless today is the menu's last pickup day of the week
    # (the job's pickup day, so its menu's days load once for every member;
    # the page checks the member's whole date again before it moves anything)
    pickup_day = params[:pickup_day]
    next_day = pickup_day && PickupMove.next_day(pickup_day)
    if next_day
      @move_label = PickupMove.label([ next_day ])
      @move_url = pickup_move_url(token: PickupMove.token_for(@user, pickup_day))
    end

    mail(to: %("#{@user.name}" <#{@user.email}>),
         cc: @user.additional_email,
         subject: "Pick up #{Setting.shop.name} today!") do |format|
      format.text
      format.mjml
    end
  end

  # Below this the menu shows "Buy credits" at the top (packs/menu/Menu.tsx),
  # and the dashboard lists the member under "Credit balance < 4".
  LOW_CREDITS = 4

  # Sent by staff from the member's admin page ("Email … a credit reminder").
  def credit_balance_email
    @user = params[:user]
    @balance = @user.credits.to_i
    @low = @balance < LOW_CREDITS

    subject = if @balance.positive?
      "You have #{@balance} #{'credit'.pluralize(@balance)} at #{Setting.shop.name}"
    else
      "You're out of credits at #{Setting.shop.name}"
    end

    mail(to: %("#{@user.name}" <#{@user.email}>),
         cc: @user.additional_email,
         subject: subject) do |format|
      format.text
      format.mjml
    end
  end

  def havent_ordered_email
    @menu = params[:menu]
    @user = params[:user]

    mail(to: %("#{@user.name}" <#{@user.email}>),
         cc: @user.additional_email,
         subject: "Make your selection soon! #{Setting.shop.name} - #{@menu.name}") do |format|
      format.text
      format.mjml
    end
  end
end
