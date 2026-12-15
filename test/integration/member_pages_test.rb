require "test_helper"

# The member site's layout and small pages: language, fonts, flash colors,
# labels and autocomplete hints, sign-in words.
class MemberPagesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  test "the layout says its language, and the charset comes before the title" do
    get "/users/sign_in"
    assert_response :success
    assert_select "html[lang=en]"
    head = css_select("head > *")
    assert_equal "meta", head.first.name
    assert_equal "utf-8", head.first["charset"]
    assert_operator head.index { |el| el.name == "title" }, :>, 0
  end

  test "the layout loads its fonts with a link, not from inside the stylesheet" do
    get "/users/sign_in"
    assert_select "link[rel=preconnect][href='https://fonts.gstatic.com'][crossorigin]"
    assert_select "link[rel=stylesheet][href^='https://fonts.googleapis.com/css2?family=Raleway:wght@300;400;500;600;700&family=Oswald:wght@400']"
  end

  test "the pizza kitchen stylesheet doesn't import its fonts; its layouts link them" do
    refute_match(/@import url\(.*fonts\.googleapis/, Rails.root.join("app/assets/stylesheets/pizza_kitchen.scss").read)
    %w[pizza_kitchen pizza_labels].each do |layout|
      assert_match(/render "layouts\/google_fonts", families: "family=Raleway:wght@400;600;700&family=Oswald:wght@400;500"/,
                   Rails.root.join("app/views/layouts/#{layout}.html.erb").read, layout)
    end
  end

  test "a failed sign-in shows the error style" do
    post "/users/sign_in", params: { user: { email: "nobody@example.com", password: "wrong" } }
    assert_select ".alert.flash-alert[role=alert]", /Invalid email or password/i
    assert_select ".alert-warning, .alert-primary", count: 0
  end

  test "a notice shows the calm style" do
    post "/users/password", params: { user: { email: users(:kyle).email } }
    follow_redirect!
    assert_select ".alert.flash-notice[role=status]", /You will receive an email/
    assert_select ".flash-alert", count: 0
  end

  test "the error page's feedback fields have labels and names" do
    get "/404"
    assert_select "label[for=feedback-message]"
    assert_select "textarea#feedback-message[name=message]"
    assert_select "label[for=feedback-email]"
    assert_select "input#feedback-email[name=email][autocomplete=email]"
  end

  test "editing your account offers the standard autofill hints" do
    sign_in users(:kyle)
    get "/users/edit"
    assert_select "input#user_first_name[autocomplete=given-name]"
    assert_select "input#user_last_name[autocomplete=family-name]"
    assert_select "input#user_phone[autocomplete=tel]"
  end

  test "the sign-in page's help box reads right" do
    get "/users/sign_in"
    assert_select ".alert-info h6", /Previously bought credits/
    assert_select ".alert-info p", /assigned a random password/
    assert_select "h2", "Subscriber log in"
  end
end
