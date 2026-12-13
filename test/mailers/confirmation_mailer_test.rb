require "test_helper"

class ConfirmationMailerTest < ActionMailer::TestCase
  test "order" do
    order = orders(:kyle_week1)
    Setting.pickup_instructions = "call when you get here"

    email = ConfirmationMailer.with(order: order).order_email
    assert_emails 1 do
      email.deliver_now
    end

    assert_equal [ order.user.email ], email.to
    assert_equal [ order.user.additional_email ], email.cc
    assert_includes email.subject, order.menu.name

    assert_in_both email, "Pumpkin", "items"
    assert_in_both email, "Thursday 1/3: Pumpkin", "items labeled with full weekday and date"
    assert_in_both email, "Thursday 1/3, pickup after 3pm", "pickup day summary"
    assert_in_both email, "call when you get here", "Setting.pickup_instructions"
  end

  test "order email lists each pickup day once, and skips a day with only pay it forward" do
    order = orders(:kyle_week1)
    sat = pickup_days(:w1_d2_sat)
    order.order_items.create!(item: items(:classic), quantity: 1, pickup_day: sat)
    order.order_items.create!(item: items(:classic), quantity: 1, pickup_day: sat)

    email = ConfirmationMailer.with(order: order).order_email
    email.deliver_now

    [ "Thursday 1/3", "Saturday 1/5" ].each do |day|
      assert_in_both email, "#{day}, pickup after", "summary for #{day}"
      assert_equal 1, email.text_part.body.to_s.scan("#{day}, pickup after").size, "#{day} listed once"
    end

    pif_only = Order.create!(menu: menus(:week1), user: users(:ljf))
    pif_only.order_items.create!(item: items(:pay_it_forward), quantity: 1, pickup_day: sat)
    email = ConfirmationMailer.with(order: pif_only).order_email
    email.deliver_now
    refute_includes email.text_part.body.to_s, "pickup after", "nothing to pick up"
  end

  test "order_email records the order on the ahoy message" do
    order = orders(:kyle_week1)

    ConfirmationMailer.with(order: order).order_email.deliver_now

    message = Ahoy::Message.last
    assert_equal order, message.order
    assert_equal order.menu_id, message.menu_id
  end

  # The dedup window is wall-clock time from the first send. Rendering the MJML
  # email has taken over 10s on a loaded CI runner, which let the window expire
  # between the two sends, so these tests freeze time.
  test "order_email suppresses an identical resend within the dedup window" do
    order = orders(:kyle_week1)
    freeze_time

    with_real_cache do
      assert_emails 1 do
        ConfirmationMailer.with(order: order).order_email.deliver_now
        ConfirmationMailer.with(order: order).order_email.deliver_now
      end
    end
  end

  test "order_email still sends within the window when the order content changed" do
    order = orders(:kyle_week1)
    freeze_time

    with_real_cache do
      assert_emails 2 do
        ConfirmationMailer.with(order: order).order_email.deliver_now
        order.order_items.first.update!(quantity: 3)
        ConfirmationMailer.with(order: order.reload).order_email.deliver_now
      end
    end
  end

  test "order_email sends again once the dedup window has passed" do
    order = orders(:kyle_week1)
    freeze_time

    with_real_cache do
      assert_emails 2 do
        ConfirmationMailer.with(order: order).order_email.deliver_now
        travel ConfirmationMailer::ORDER_EMAIL_DEDUP_WINDOW + 1.second
        ConfirmationMailer.with(order: order).order_email.deliver_now
      end
    end
  end

  test "credit_item" do
    credit_item = credit_items(:kyle)
    Setting.credit_purchase_note = "youre great"

    email = ConfirmationMailer.with(credit_item: credit_item).credit_email
    assert_emails 1 do
      email.deliver_now
    end

    assert_equal [ credit_item.user.email ], email.to
    assert_equal [ credit_item.user.additional_email ], email.cc
    assert_includes email.subject, Setting.shop.name

    assert_in_both email, "youre great", "Setting.pickup_instructions"
  end

  test "credits_added_email says what was added, the memo and the new balance" do
    user = users(:kyle)
    credit_item = user.credit_items.create!(quantity: 3, memo: "Sorry about the burnt loaf")

    email = ConfirmationMailer.with(credit_item: credit_item).credits_added_email
    assert_emails(1) { email.deliver_now }

    assert_equal [ user.email ], email.to
    assert_equal "We added 3 credits to your account - #{Setting.shop.name}", email.subject
    assert_in_both email, "We added 3 credits to your account!"
    assert_in_both email, "Sorry about the burnt loaf"
    balance = user.credits
    assert_in_both email, "#{balance} #{'credit'.pluralize(balance)}"
  end

  test "credits_added_email words a negative adjustment as taking credits off" do
    credit_item = users(:kyle).credit_items.create!(quantity: -1)

    email = ConfirmationMailer.with(credit_item: credit_item).credits_added_email
    email.deliver_now

    assert_equal "We adjusted your credits - #{Setting.shop.name}", email.subject
    assert_in_both email, "We took 1 credit off your account."
    refute_includes email.text_part.body.to_s, "Note from us"
  end

  test "comp_link_email says who sent it, what's left, and has the member's own menu link" do
    link = comp_links(:laura_bread) # $25 of bread from Russell, claimed by Laura
    laura = users(:ljf)

    email = ConfirmationMailer.with(comp_link: link).comp_link_email
    assert_emails(1) { email.deliver_now }

    assert_equal [ laura.email ], email.to
    assert_equal "Russell sent you $25.00 of bread - #{Setting.shop.name}", email.subject
    assert_in_both email, "Russell sent you $25.00 of bread"
    assert_in_both email, "$25.00"
    assert_includes email.text_part.body.to_s, "uid=#{laura.hashid}"
    assert_in_both email, "not things we sell from other makers"
  end

  private

  # test env uses :null_store, which never reports a key as existing, so the
  # dedup guard only kicks in against a real cache store
  def with_real_cache
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rails.cache = original
  end

  def assert_in_both(email, substring, msg = nil)
    assert_includes email.html_part.body.to_s, substring, msg
    assert_includes email.text_part.body.to_s, substring, msg
  end
end
