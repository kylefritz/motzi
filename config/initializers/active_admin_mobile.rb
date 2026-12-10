# Phone support for /admin (the file name sorts after active_admin.rb, so
# ActiveAdmin is loaded and its own head module is already in place).
#
# ActiveAdmin emits no viewport meta tag, so a phone laid every admin page out
# at 980px or wider and scaled it down to ~5px text. This adds the tag, plus the
# small script behind the responsive shell (app/javascript/entrypoints/admin_mobile.ts:
# the Menu button, filter toggles and table cards). The styles live in
# app/assets/stylesheets/admin/.
#
# Devise's sign-in pages use the member layout, which has its own viewport tag.
module AdminMobileHead
  def build_active_admin_head
    super
    within head do
      meta name: "viewport", content: "width=device-width, initial-scale=1"
      text_node helpers.vite_typescript_tag("admin_mobile")
      # "Ask Kyle to change something" (#544), on every admin page
      text_node helpers.render("shared/ask_kyle")
    end
  end
end
ActiveAdmin::Views::Pages::Base.prepend(AdminMobileHead)
