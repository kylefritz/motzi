require "test_helper"

class CreditBundleTest < ActiveSupport::TestCase
  test "users credit items" do
    assert CreditBundle.create(credits: 20, price: 20).valid?
    refute CreditBundle.create(credits: 20, price: CreditBundle::MAX_PRICE + 1).valid?
    refute CreditBundle.create(credits: CreditBundle::MAX_CREDITS + 1, price: 20).valid?
  end

  # /subscribe divides the price by credits and credits by breads per week
  test "credits and breads per week must be more than 0" do
    refute CreditBundle.new(credits: 0, price: 20).valid?
    refute CreditBundle.new(credits: -5, price: 20).valid?
    refute CreditBundle.new(credits: 20, price: 20, breads_per_week: 0).valid?
    refute CreditBundle.new(credits: 20, price: 20, breads_per_week: -1).valid?
    assert CreditBundle.new(credits: 20, price: 20, breads_per_week: 0.5).valid?
  end
end
