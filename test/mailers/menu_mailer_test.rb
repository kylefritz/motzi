require "test_helper"

class MenuMailerTest < ActionMailer::TestCase
  test "weekly_menu_email" do
    user = users(:kyle)
    menu = menus(:week2)

    email = MenuMailer.with(user: user, menu: menu).weekly_menu_email
    assert_emails 1 do
      email.deliver_now
    end

    assert_equal [ user.email ], email.to
    assert_equal [ user.additional_email ], email.cc
    assert_includes email.subject, menu.name
    assert_in_both email, "Another great market yesterday", "includes bakers note"
    assert_includes email.html_part.body.to_s, "credits remaining", "includes credits in html"
    assert_includes email.text_part.body.to_s, "credits remaining", "includes credits in text"

    assert_in_both email, "Manage email preferences", "includes unsubscribe link in footer"

    # RFC 8058 one-click unsubscribe headers
    assert_match(/menu\?.*tab=email.*uid=/, email["List-Unsubscribe"].value, "List-Unsubscribe links to email preferences")
    assert_equal "List-Unsubscribe=One-Click", email["List-Unsubscribe-Post"].value
  end

  # A week with no bread menu: the pizza menu goes out on its own.
  # The test email (or preview) goes before the send that opens ordering,
  # so it mustn't say orders open later
  test "a pizza-only email sent before the menu is emailed says when to order by" do
    menu = menus(:pizza_night)
    menu.update!(emailed_at: nil)
    assert menu.emails_on_its_own?

    travel_to Time.zone.parse("2026-12-07 10:00") do
      email = MenuMailer.with(user: users(:kyle), menu: menu).weekly_menu_email
      email.deliver_now
      assert_in_both email, "Order by Thu 12/10 at 4:00pm."
      refute_includes email.text_part.body.to_s, "Orders open when"
      refute_includes email.html_part.body.to_s, "Orders open when"
    end
  end

  test "weekly_menu_email for a pizza menu is pizza-only" do
    user = users(:kyle)
    menu = menus(:pizza_night)
    menu.update!(emailed_at: Time.zone.parse("2026-12-07 10:00"))

    travel_to Time.zone.parse("2026-12-07 10:00") do
      email = MenuMailer.with(user: user, menu: menu).weekly_menu_email
      email.deliver_now

      html = email.html_part.body.to_s
      text = email.text_part.body.to_s

      assert_equal "#{Setting.shop.name} - Pizza Mazone", email.subject
      assert_in_both email, "Ezra's pizza night!", "the menu note"
      assert_in_both email, "Plain Red Pizza"
      assert_in_both email, "Thursday 12/10, pickup 6:00pm–8:30pm. Order by Thu 12/10 at 4:00pm."
      assert_in_both email, "timed to your pickup. Please come at your time."
      refute_includes text, "cooling", "the shortened oven line"
      refute_includes html, "isn&#39;t out yet"
      refute_includes html, "isn't out yet"
      assert_in_both email, "credits remaining", "credits pay for pizza"
      assert_in_both email, "Manage email preferences"
      assert_includes html, "Sweet &amp; Spicy Pizza"
      assert_includes text, "Sweet & Spicy Pizza (vegan), $30"

      assert_includes html, "Order Pizza"
      assert_includes text, "/menu?uid=#{user.hashid}#pizza", "signs in and opens the Pizza tab"
      assert_match(/menu%3Fuid%3D#{user.hashid}%23pizza|menu\?uid=#{user.hashid}#pizza/, html)

      refute_includes html, "View This Week's Menu", "no bread menu button"
      refute_includes html, "pickup after", "no bread ordering-deadline table"
      refute_includes text, "This week's menu:"
    end
  end

  private
  def assert_in_both(email, substring, msg = nil)
    assert_includes email.html_part.body.to_s, substring, msg
    assert_includes email.text_part.body.to_s, substring, msg
  end
end
