# Small view helpers for the phone-first admin pages (dashboard quick bar,
# users index, user page, pickup list).
module AdminPagesHelper
  MAILER_LABELS = {
    "MenuMailer#weekly_menu_email" => "Weekly menu",
    "ReminderMailer#havent_ordered_email" => "Haven't ordered reminder",
    "ReminderMailer#day_of_email" => "Day-of reminder",
    "ConfirmationMailer#order_email" => "Order confirmation",
    "ConfirmationMailer#credit_email" => "Credit receipt"
  }.freeze

  # "MenuMailer#weekly_menu_email" → "Weekly menu"; anything unknown as stored.
  def mailer_label(mailer)
    MAILER_LABELS.fetch(mailer.to_s, mailer.to_s)
  end

  # "3 days ago" with the exact time on hover; nil for no time.
  def ago_tag(time)
    return if time.nil?

    content_tag(:span, "#{time_ago_in_words(time)} ago", title: time.in_time_zone.strftime("%a %-m/%-d/%y %-l:%M%P"))
  end

  # A member's four email switches as small on/off tags. Off ones stay
  # readable (struck through) so the row says what the member opted out of.
  def email_pref_tags(user, short: false)
    prefs = [
      [ short ? "Menu" : "Weekly menu", user.receive_weekly_menu? ],
      [ short ? "Reminder" : "Haven't ordered reminder", user.receive_havent_ordered_reminder? ],
      [ short ? "Day-of" : "Day-of reminder", user.receive_day_of_reminder? ]
    ]
    prefs << [ "Mailing list", user.mailing_list? ] unless short
    safe_join(prefs.map do |label, on|
      content_tag(:span, label, class: "status_tag ap-pref #{on ? 'yes' : 'no'}", title: "#{label}: #{on ? 'on' : 'off'}")
    end, " ")
  end

  # The pickup day the dashboard quick bar links to: just one, today's or the
  # next one (a list of every upcoming date was a wall of buttons). Once the
  # week's last pickup has passed, the most recent one, so there is always a
  # list to open. Other days are a tap away on the pickup days page.
  def quick_bar_pickup_days(menus, today: Time.zone.today)
    days = menus.compact.flat_map { |menu| menu.pickup_days.to_a }
                .sort_by(&:pickup_at).uniq { |pd| pd.pickup_at.to_date }
    upcoming = days.select { |pd| pd.pickup_at.to_date >= today }
    upcoming.first(1).presence || days.last(1)
  end

  # "3–6pm" when the day has an end time, otherwise "from 3pm".
  def pickup_window(pickup_day)
    clock = ->(t) { t.strftime("%-l:%M%P").sub(":00", "") }
    if pickup_day.pickup_end_at
      "#{clock.(pickup_day.pickup_at)}–#{clock.(pickup_day.pickup_end_at)}"
    else
      "from #{clock.(pickup_day.pickup_at)}"
    end
  end
end
