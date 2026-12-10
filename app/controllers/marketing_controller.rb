class MarketingController < ApplicationController
  layout "marketing"
  skip_before_action :authenticate_user!
  skip_before_action :push_gon
  # Every marketing page (including POST /contact) stays dark until
  # Setting.homepage is "marketing"; until then "/" behaves like it did before
  # the marketing site existed and redirects to the menu.
  before_action :require_marketing_visible
  # Each page controller names its MarketingPage ("about"); a hidden page is
  # a 404 for everyone but admins, who can still open and edit it (#544).
  class_attribute :page_slug
  before_action :load_page

  helper_method :marketing_visible?, :previewing_marketing?

  private

  def load_page
    slug = current_page_slug or return
    @page = MarketingPage.for(slug)
    raise ActionController::RoutingError, "Not Found" if @page.nil? || (@page.hidden? && !marketing_editor?)
  end

  def current_page_slug
    self.class.page_slug
  end

  def require_marketing_visible
    redirect_to "/menu" unless marketing_visible?
  end

  def marketing_visible?
    Setting.marketing_live? || previewing_marketing?
  end

  # An admin looking at the not-yet-live site; drives the preview pill.
  def previewing_marketing?
    !Setting.marketing_live? && user_signed_in? && current_user.previewing_marketing?
  end
end
