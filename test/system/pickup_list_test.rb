require "application_system_test_case"

# The pickup list at the counter (Maya's asks): tapping "Picked up" drops the
# member to the Picked up section at the bottom, "Still to pick up" counts
# down, and tapping again puts them back. Ticks are kept in the browser.
class PickupListSystemTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  teardown { Warden.test_reset! }

  test "a picked-up member drops to the bottom and the tally counts down" do
    thu = pickup_days(:w1_d1_thurs)
    login_as users(:kyle), scope: :user
    visit "/admin/pickup_days/#{thu.id}"

    kyle = "li.ap-pickup-row[data-ap-key='#{users(:kyle).id}']"
    assert_selector "#pickup-rows #{kyle}"
    assert_no_selector "#pickup-done-section"
    assert_selector "#pickup-tally li[data-ap-tally-item='Pumpkin'] .ap-tally-count", text: "1"
    assert_selector "#ap-tally-total", text: /2 items/i

    find("#{kyle} .ap-pick").click
    assert_selector "#pickup-done #{kyle}.ap-picked"
    assert_no_selector "#pickup-rows #{kyle}"
    assert_selector "#pickup-done-section #ap-picked-count", text: "1"
    assert_selector "#pickup-tally li.ap-tally-zero[data-ap-tally-item='Pumpkin'] .ap-tally-count", text: "0"
    assert_selector "#ap-tally-total", text: /1 item/i

    # the tick survives a reload on this device
    visit "/admin/pickup_days/#{thu.id}"
    assert_selector "#pickup-done #{kyle}"

    find("#{kyle} .ap-pick").click
    assert_selector "#pickup-rows #{kyle}"
    assert_no_selector "#pickup-done-section"
    assert_selector "#ap-tally-total", text: /2 items/i
  end
end
