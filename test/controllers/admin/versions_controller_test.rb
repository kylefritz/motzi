require "test_helper"

class Admin::VersionsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def setup
    sign_in users(:kyle)
    PaperTrail.request.whodunnit = ->() { users(:kyle).id }

    # attribute two changes to kyle
    menus(:week2).make_current!
    menus(:week1).make_current!
  end

  test "get index" do
    get "/admin/versions"
    assert_response :success

    # 2x menu.make_current! (signing in records no version: VersionPolicy::USER_SKIP)
    assert_select "tbody tr", 2, "num_versions=#{PaperTrail::Version.count}"

    # Plain columns: no per-row item lookup and no object YAML
    assert_select "th.col-item_type"
    assert_select "th.col-whodunnit"
    assert_select "th.col-item", 0
    assert_select "th.col-object", 0
  end

  test "get show" do
    obj = PaperTrail::Version.first
    get "/admin/versions/#{obj.id}"
    assert_response :success
  end
end
