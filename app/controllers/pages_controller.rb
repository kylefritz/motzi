# A marketing page an admin added on the site (/holiday-hours), #544. The
# route only matches a slug that is a page; hidden ones 404 for visitors.
class PagesController < MarketingController
  def show
  end

  private

  def current_page_slug
    params[:slug]
  end
end
