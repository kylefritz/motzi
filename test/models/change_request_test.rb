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
end
