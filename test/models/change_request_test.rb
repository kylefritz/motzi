require "test_helper"

class ChangeRequestTest < ActiveSupport::TestCase
  def chef
    @chef ||= User.create!(first_name: "Ezra", last_name: "Chef", email: "ezra@example.com",
                           password: "pizzapizza", pizza_chef: true)
  end

  test "only admins and pizza chefs send requests" do
    assert ChangeRequest.sender?(users(:kyle))
    assert ChangeRequest.sender?(chef)
    assert_not ChangeRequest.sender?(users(:ljf))
    assert_not ChangeRequest.sender?(nil)
  end

  test "a chef sees only their own; admins see all; members see none" do
    mine = ChangeRequest.create!(user: chef, page: "/admin/pizza", body: "The Move button is too small")
    theirs = ChangeRequest.create!(user: users(:russell), page: "/", body: "Say we're closed the 24th")
    assert_equal [ mine ], ChangeRequest.visible_to(chef).to_a
    assert_equal [ change_requests(:bigger_search), mine, theirs ].sort_by(&:id), ChangeRequest.visible_to(users(:kyle)).order(:id).to_a
    assert_empty ChangeRequest.visible_to(users(:ljf))
    assert_empty ChangeRequest.visible_to(nil)
  end

  test "a request has to say something: words, a pin or a drawing" do
    assert_not ChangeRequest.new(user: chef, page: "/menu").valid?
    assert ChangeRequest.new(user: chef, page: "/menu", strokes: 1).valid?
    assert ChangeRequest.new(user: chef, page: "/menu", pins: [ { "n" => 1 } ]).valid?
  end

  test "pins are numbered and trimmed" do
    pins = ChangeRequest.clean_pins([ { "x" => "12.34", "y" => 5, "id" => "#orders", "label" => "Move", "evil" => "x" }, { "x" => "nope" } ])
    assert_equal [ { "n" => 1, "x" => 12.3, "y" => 5.0, "id" => "#orders", "label" => "Move" },
                   { "n" => 2, "x" => nil, "y" => nil, "id" => nil, "label" => nil } ], pins
    assert_equal ChangeRequest::MAX_PINS, ChangeRequest.clean_pins(Array.new(60) { {} }).size
  end

  test "the picture is a JPEG data URL; anything else is ignored" do
    request = ChangeRequest.create!(user: chef, page: "/menu", strokes: 1)
    request.attach_picture("data:text/html;base64,#{Base64.strict_encode64('<script>')}")
    request.attach_picture("data:image/jpeg;base64,#{Base64.strict_encode64('not a jpeg')}")
    assert_not request.picture.attached?
    request.attach_picture("data:image/jpeg;base64,#{Base64.strict_encode64(file_fixture('pizza.jpg').binread)}")
    assert request.picture.attached?
    assert_equal "image/jpeg", request.picture.content_type
  end

  test "a reply closes the request unless it asks a question" do
    request = ChangeRequest.create!(user: chef, page: "/menu", body: "Bigger button")
    request.reply!("Which button?", status: "open")
    assert request.open?
    request.reply!("Done in #545")
    assert_equal "done", request.status
    assert_equal "Done in #545", request.reply
    assert request.replied_at
    assert_not_includes ChangeRequest.pending, request
  end

  test "an agent can't close a request as done without the PR or issue that resolved it" do
    request = ChangeRequest.create!(user: chef, page: "/menu", body: "Bigger button")
    error = assert_raises(ActiveRecord::RecordInvalid) { request.reply!("Done", require_link: true) }
    assert_match(/link the PR or issue/, error.message)
    assert request.reload.open?
    assert_nil request.reply

    # a question back, or not doing it, needs no link
    request.reply!("Which button?", status: "open", require_link: true)
    request.reply!("Not this month", status: "wontfix", require_link: true)
    assert_nil request.resolved_by_url

    request.reply!("Made it full width", resolved_by: ChangeRequest.github_url(:pr, "545"), require_link: true)
    assert_equal "done", request.status
    assert_equal "https://github.com/kylefritz/motzi/pull/545", request.resolved_by_url
    assert_equal "PR #545", request.resolved_by_label
    # a later reply keeps the link it already has
    request.reply!("Also widened the Cancel button", require_link: true)
    assert_equal "https://github.com/kylefritz/motzi/pull/545", request.resolved_by_url
  end

  test "the resolving link is a GitHub PR or issue: a number, #number or a full link" do
    assert_equal "https://github.com/kylefritz/motzi/pull/545", ChangeRequest.github_url(:pr, "#545")
    assert_equal "https://github.com/kylefritz/motzi/issues/544", ChangeRequest.github_url(:issue, " 544 ")
    assert_equal "https://github.com/kylefritz/motzi/issues/544", ChangeRequest.github_url(:pr, "https://github.com/kylefritz/motzi/issues/544")
    assert_nil ChangeRequest.github_url(:pr, "soon")
    assert_nil ChangeRequest.github_url(:pr, "https://example.com/pull/1")
    assert_nil ChangeRequest.github_url(:pr, "")

    request = ChangeRequest.new(user: chef, page: "/menu", body: "x", resolved_by_url: "javascript:alert(1)")
    assert_not request.valid?
    request.resolved_by_url = "https://github.com/kylefritz/motzi/issues/544"
    assert request.valid?
    assert_equal "Issue #544", request.resolved_by_label
  end

  # production 500'd on 2026-12-10 when a binary string reached the marketing copy
  test "a binary string is stored as UTF-8, never raw" do
    binary = "Caf\xC3\xA9 button \xFF too small".b
    request = ChangeRequest.create!(user: chef, page: "/menu".b, body: binary, link: "http://example.com/menu".b,
                                    pins: [ { "x" => 1, "y" => 2, "id" => "#caf\xC3\xA9".b, "label" => "Caf\xC3\xA9 \xFF".b } ])
    request.reply!("Fait \xC3\xA0 la main \xFF".b, status: "wontfix")
    request.reload
    [ request.body, request.reply, request.page, request.link, request.pins.first["label"], request.pins.first["id"] ].each do |value|
      assert_equal Encoding::UTF_8, value.encoding
      assert value.valid_encoding?
    end
    assert_equal "Café button \uFFFD too small", request.body
    assert_equal "Café \uFFFD", request.pins.first["label"]
    assert_nothing_raised { request.to_json }
  end
end
