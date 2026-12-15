require "test_helper"

# Admin filters (q[...]) go through Ransack; secrets and sign-in details must
# not be searchable, or an admin URL could read them a character at a time.
class ApplicationRecordTest < ActiveSupport::TestCase
  test "users' passwords, tokens and sign-in IPs aren't ransackable" do
    attrs = User.ransackable_attributes
    %w[encrypted_password reset_password_token reset_password_sent_at remember_created_at
       current_sign_in_ip last_sign_in_ip].each do |secret|
      assert_not_includes attrs, secret
    end
    %w[first_name last_name email phone created_at].each do |ok|
      assert_includes attrs, ok
    end
  end

  test "any *_token column isn't ransackable" do
    assert_not_includes Ahoy::Visit.ransackable_attributes, "visit_token"
    assert_not_includes Ahoy::Visit.ransackable_attributes, "visitor_token"
    assert_includes Ahoy::Visit.ransackable_attributes, "browser"
  end

  test "a q[] condition on a denied column is ignored, not applied" do
    assert_equal User.count, User.ransack(encrypted_password_start: "$2a$").result.count
    assert_equal User.count, User.ransack(reset_password_token_present: true).result.count
  end
end
