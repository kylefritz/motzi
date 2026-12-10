require "test_helper"

# Maya (staff text, 12/10): the note above the price at checkout is editable
# in Admin → Marketing Site, like the marketing pages' words.
class PayWhatYouCanNoteTest < ActionDispatch::IntegrationTest
  def setup
    menus(:week2).make_current!
  end

  test "the menu carries the note, and an edit shows right away" do
    get "/menu.json"
    assert_response :success
    note = JSON.parse(response.body)["menu"]["payWhatYouCanHtml"]
    assert_match "We trust your assessment of what you can pay", note

    MarketingCopy.update!("pay_what_you_can" => "Pay what feels right. **Or nothing.**")
    get "/menu.json"
    assert_equal "<p>Pay what feels right. <strong>Or nothing.</strong></p>\n",
                 JSON.parse(response.body)["menu"]["payWhatYouCanHtml"]
  end

  test "the note is escaped, never raw HTML" do
    MarketingCopy.update!("pay_what_you_can" => "<script>alert(1)</script>")
    get "/menu.json"
    refute_match "<script>", JSON.parse(response.body)["menu"]["payWhatYouCanHtml"]
  end
end
