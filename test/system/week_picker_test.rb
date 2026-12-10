require "application_system_test_case"

# The calendar week picker (WeekPicker, app/javascript/lib/weekPicker.ts) in a
# real browser: the select becomes a calendar, keyboard picking works, and the
# picked week id is what the form saves.
class WeekPickerSystemTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  AXE_SOURCE_PATH = Rails.root.join("node_modules/axe-core/axe.min.js")

  teardown { Warden.test_reset! }

  test "Ezra picks a pizza week on the calendar" do
    chef = User.create!(first_name: "Ezra", last_name: "Oven", email: "ezra@example.com",
                        password: "pizzapizza", phone: "410-555-0100", pizza_chef: true)
    login_as chef, scope: :user
    visit "/admin/pizza/weeks/new"

    assert_no_selector "select[name='week[week_id]']"
    assert_selector ".week-picker-panel [role=listbox]" # opens on this page
    assert_selector "[role=option] .week-picker-stamp", text: /this week/i
    assert_no_critical_accessibility_violations(".week-picker")

    hidden = find("input[type=hidden][name='week[week_id]']", visible: false)
    first_pick = hidden.value
    find("[role=listbox]").send_keys(:down, :enter)
    assert_no_selector ".week-picker-panel [role=listbox]"
    picked = hidden.value
    assert_not_equal first_pick, picked
    assert_selector ".week-picker-summary", text: picked

    click_on "Create week"
    assert_text "is ready to fill in"
    assert Menu.unscoped.preorder.exists?(week_id: picked)
  end

  test "admin menu form: taken weeks follow the menu type, and the pick is saved" do
    login_as users(:kyle), scope: :user
    next_week = (Time.zone.now + 1.week).week_id
    Menu.create!(name: "taken", week_id: next_week, menu_type: "holiday")

    visit "/admin/menus/new"
    find(".week-picker-summary").click
    taken_row = find("[role=option][aria-label*='#{next_week}']")
    assert_nil taken_row["aria-disabled"]

    select "Holiday", from: "Menu type"
    assert_selector "[role=option][aria-label*='#{next_week}'][aria-disabled=true][title='Has a holiday menu']"

    select "Regular", from: "Menu type"
    find(".week-picker-summary").click unless has_selector?("[role=listbox]")
    find("[role=listbox]").send_keys(:down, :down, :enter)
    picked = find("input[type=hidden][name='menu[week_id]']", visible: false).value

    fill_in "Name", with: "Picked on the calendar"
    click_on "Create Menu"
    assert_text(/Picked on the calendar/i) # the admin page title is uppercased in CSS
    assert_equal picked, Menu.unscoped.find_by!(name: "Picked on the calendar").week_id
  end

  private

  def assert_no_critical_accessibility_violations(selector)
    page.execute_script(AXE_SOURCE_PATH.read)
    violations = page.evaluate_async_script(<<~JS, selector)
      const [context, done] = [arguments[0], arguments[arguments.length - 1]];
      axe.run(context, { resultTypes: ["violations"] })
        .then((results) => done(results.violations.map((v) => ({ id: v.id, impact: v.impact, help: v.help }))))
        .catch((error) => done([{ id: "axe-error", impact: "critical", help: String(error) }]));
    JS
    serious = violations.select { |v| %w[critical serious].include?(v["impact"]) }
    assert_empty serious, "accessibility violations in #{selector}: #{violations.inspect}"
  end
end
