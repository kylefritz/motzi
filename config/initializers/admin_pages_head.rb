# The phone-first admin pages (dashboard quick bar, member search, user page,
# pickup list) ship their own small stylesheet and script:
# app/assets/stylesheets/admin_pages.scss (classes prefixed ap-) and
# app/javascript/entrypoints/admin_pages.ts. Both go in every admin page's head.
module AdminPagesHead
  def build_active_admin_head
    super
    within head do
      text_node helpers.stylesheet_link_tag("admin_pages")
      text_node helpers.vite_typescript_tag("admin_pages")
    end
  end
end
ActiveAdmin::Views::Pages::Base.prepend(AdminPagesHead)

# An index page can put a partial above its table by defining the helper
# `admin_index_top_partial` in its controller (the users index does, for the
# member search box). The partial renders even when nothing matches, where
# ActiveAdmin would otherwise only say "There are no Users yet"; the partial
# shows its own empty state for a ?search= with no hits.
module AdminPagesIndexTop
  def main_content
    partial = helpers.try(:admin_index_top_partial)
    text_node helpers.render(partial) if partial
    super
  end

  protected

  def render_blank_slate
    return if helpers.try(:admin_index_top_partial) && params[:search].present?

    super
  end
end
ActiveAdmin::Views::Pages::Index.prepend(AdminPagesIndexTop)
