require "test_helper"

# Operator-facing mail goes out from its own address so it can be routed
# separately from customer menu/reminder/confirmation mail (#405).
class OpsMailerTest < ActionMailer::TestCase
  CUSTOMER_FROM = "no-reply@motzibread.com".freeze
  OPS_FROM = "ops@motzibread.com".freeze

  test "default ops from-address is on the sending domain and distinct from customer mail" do
    assert_equal "Motzi Ops <#{OPS_FROM}>", OpsMailer.from_address

    customer = MenuMailer.with(menu: menus(:week1), user: users(:kyle)).weekly_menu_email
    ops = BackupAlertMailer.backup_failed("RuntimeError", "boom")
    refute_equal customer.from, ops.from
  end

  test "a backup alert goes to Kyle alone, not his additional email (Meg's)" do
    email = BackupAlertMailer.backup_failed("RuntimeError", "boom")
    assert_equal [ users(:kyle).email ], email.to
    assert_empty Array(email.cc)
  end

  test "OPS_MAIL_FROM overrides the ops from-address" do
    with_env("OPS_MAIL_FROM" => "Bakery Robot <robot@motzibread.com>") do
      assert_equal "Bakery Robot <robot@motzibread.com>", OpsMailer.from_address
      email = BackupAlertMailer.backup_failed("RuntimeError", "boom")
      assert_equal [ "robot@motzibread.com" ], email.from
    end
  end

  test "anomaly report comes from the ops address and keeps the analysis reply routing" do
    analysis = anomaly_analyses(:week1_analysis)
    email = AnomalyMailer.with(analysis: analysis).anomaly_report

    assert_equal [ OPS_FROM ], email.from
    assert_equal [ "motzi-analysis-replies@thepuff.co" ], email.reply_to
    assert_equal "analysis-#{analysis.id}@motzibread.com", email.message_id
  end

  test "backup alerts come from the ops address" do
    assert_equal [ OPS_FROM ], BackupAlertMailer.backup_failed("RuntimeError", "boom").from
  end

  test "feedback notifications come from the ops address" do
    feedback = Feedback.create!(source: "menu", message: "hi")
    assert_equal [ OPS_FROM ], FeedbackMailer.with(feedback: feedback).feedback_received.from
  end

  test "kyle_email is Kyle's address, or nil without a Kyle user" do
    assert_equal User::KYLE_EMAIL, OpsMailer.kyle_email
    users(:kyle).update_columns(email: "someone-else@example.com")
    assert_nil OpsMailer.kyle_email
  end

  test "with no Kyle user, mail to Kyle is skipped instead of raising" do
    users(:kyle).update_columns(email: "someone-else@example.com")
    analysis = anomaly_analyses(:week1_analysis)
    feedback = Feedback.create!(source: "menu", message: "hi")

    assert_no_emails do
      BackupAlertMailer.backup_failed("RuntimeError", "boom").deliver_now
      AnomalyMailer.with(analysis: analysis, reason: :requested).anomaly_report.deliver_now
      FeedbackMailer.with(feedback: feedback).feedback_received.deliver_now
      ChangeRequestMailer.new_request(change_requests(:bigger_search)).deliver_now
    end
  end

  test "requests for Kyle come from the ops address" do
    email = ChangeRequestMailer.new_request(change_requests(:bigger_search))
    assert_equal [ OPS_FROM ], email.from
  end

  test "customer menu email still comes from the customer address" do
    email = MenuMailer.with(menu: menus(:week1), user: users(:kyle)).weekly_menu_email
    assert_equal [ CUSTOMER_FROM ], email.from
  end
end
