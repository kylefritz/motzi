class SendWeeklyMenuJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: "send_weekly_menu"

  def self.users_to_email_count(menu)
    users_to_email(menu).count
  end

  def perform(menu_id = nil)
    # Use the provided menu_id if available, otherwise fall back to current menu
    menu = menu_id ? Menu.find(menu_id) : Menu.current

    users = self.class.users_to_email(menu)
    count = users.count

    add_comment! menu, "SendWeeklyMenuJob: Starting to queue #{count} emails for menu #{menu.id}"

    # email each individual user
    users.find_each do |user|
      begin
        # Changed on 1/31/2022 to deliver_later.
        # Maybe should use args to decide between deliver_now & deliver_later.
        MenuMailer.with(menu: menu, user: user).weekly_menu_email.deliver_later
      rescue => e
        Rails.logger.error "Failed to send menu email to user #{user.id}: #{e.message}"
        Rails.error.report(e, handled: true, severity: :warning,
                              context: { job: self.class.name, job_id: job_id, user_id: user.id, menu_id: menu.id })
      end
    end

    add_comment! menu, "SendWeeklyMenuJob: Completed queueing #{count} emails for menu #{menu.id}"

    ActivityEvent.log(
      action: "weekly_menu_email_sent",
      week_id: menu.week_id,
      description: "Weekly menu email queued for #{count} recipients",
      metadata: { menu_id: menu.id, count: count }
    )

    # TODO: ideas to "fix" send_weekly_menu_job
    #
    # Add recurring job that looks for current menu and then looks for the "emailed at" comment on the menu.
    # If the comment is there but there are not enough emails in the database, re-run SendWeeklyMenuJob
    #

    count # Return count of emails queued
  end

  def self.users_to_email(menu)
    # don't send to same people twice
    already_got_menu = Set[*menu.messages.where(mailer: "MenuMailer#weekly_menu_email").pluck(:user_id)]
    User.receive_weekly_menu.where.not(id: already_got_menu)
  end
end
