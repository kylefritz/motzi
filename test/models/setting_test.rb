require "test_helper"

class SettingTest < ActiveSupport::TestCase
  test "pickup instructions" do
    Setting.pickup_instructions = nil
    assert_nil Setting.pickup_instructions
    assert_equal "", Setting.pickup_instructions_html

    Setting.pickup_instructions = "#yo yo\n##yo yo"
    refute_nil Setting.pickup_instructions
    refute_nil Setting.pickup_instructions_html
  end

  test "staff notes keep formatting but lose scripts and javascript: links" do
    note = "**Hi** <script>alert(1)</script> [x](javascript:alert(2)) <a href=\"javascript:alert(3)\">y</a>"
    Setting.pickup_instructions = note
    Setting.credit_purchase_note = note
    Setting.signup_form_note = note

    [ Setting.pickup_instructions_html, Setting.credit_purchase_note_html, Setting.signup_form_note_html ].each do |html|
      assert_includes html, "<strong>Hi</strong>"
      assert_not_includes html, "<script"
      assert_not_includes html, "javascript:"
    end
  ensure
    Setting.pickup_instructions = nil
    Setting.credit_purchase_note = nil
    Setting.signup_form_note = nil
  end

  test "a note stored as binary (the 2026-07-14 incident) comes out as UTF-8" do
    Setting.signup_form_note = "credits — optional".b
    html = Setting.signup_form_note_html
    assert_equal Encoding::UTF_8, html.encoding
    assert_includes html, "credits — optional"
  ensure
    Setting.signup_form_note = nil
  end

  test "homepage defaults to the menu and marketing is not live" do
    assert_equal "menu", Setting.homepage
    refute Setting.marketing_live?
  end

  test "homepage set to marketing makes the marketing site live" do
    Setting.homepage = "marketing"
    assert Setting.marketing_live?
    Setting.homepage = "menu"
    refute Setting.marketing_live?
  ensure
    Setting.homepage = "menu"
  end

  test "homepage only accepts menu or marketing" do
    assert_raises(ActiveRecord::RecordInvalid) { Setting.homepage = "wix" }
    record = Setting.new(var: "homepage", value: "bogus")
    refute record.valid?
    assert Setting.new(var: "homepage", value: "marketing").valid?
  end
end
