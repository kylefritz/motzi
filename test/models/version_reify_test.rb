require "test_helper"

# PaperTrail YAML holds Time and BigDecimal values; reify must be able to load
# them (config.active_record.yaml_column_permitted_classes).
class VersionReifyTest < ActiveSupport::TestCase
  test "reify restores an item as it was, timestamps and price included" do
    item = items(:classic)
    old_price = item.price
    old_updated_at = item.updated_at
    item.update!(price: old_price + 1, description: "changed")

    before = item.versions.last.reify
    assert_equal old_price, before.price
    assert_kind_of BigDecimal, before.price
    assert_equal old_updated_at.to_i, before.updated_at.to_i
  end

  test "reify restores a user without the skipped secrets" do
    user = users(:adrian)
    old_first_name = user.first_name
    user.update!(first_name: "Adrienne")

    before = user.versions.last.reify
    assert_equal old_first_name, before.first_name
    assert_equal "", before.encrypted_password.to_s
  end
  test "a settings change is versioned once and reifies" do
    Setting.homepage = "menu"
    record = Setting.find_by!(var: "homepage")
    assert_difference -> { PaperTrail::Version.where(item_type: "RailsSettings::Base", item_id: record.id).count }, 1 do
      Setting.homepage = "marketing"
    end

    before = PaperTrail::Version.where(item_type: "RailsSettings::Base", item_id: record.id).last.reify
    assert_equal "homepage", before.var
  ensure
    Setting.homepage = "menu"
  end
end
