# /pizza (#449): a link that stays the same every week, for the Instagram
# bio. Since #489 the pizza menu lives in a Pizza tab on /menu, so the page
# is a link preview card (og tags) that sends the browser on to /menu#pizza.
# /pizza.json is that tab's data: the next pre-order menu
# (Menu.current_preorder), opening with the week's menu email, open, or
# closed after its deadlines. Orders are placed through OrdersController.
class PreordersController < ApplicationController
  include UserHashidable

  def show
    # hidden until launch (Setting.preorders_public): a 404 like any other
    raise ActionController::RoutingError, "Not Found" unless preorders_visible?

    @menu =
      if params[:menu_id].present? && current_admin_user.present?
        Menu.preorder.find(params[:menu_id]) # admin preview of any pre-order menu
      else
        Menu.current_preorder
      end

    respond_to do |format|
      format.html do
        @menu_url = pizza_tab_url
        render layout: false
      end
      format.json
    end
  end

  private

  # /menu#pizza, keeping a menu-email link's uid and an admin's preview
  def pizza_tab_url
    query = { uid: params[:uid].presence, pizza_menu_id: (@menu&.id if params[:menu_id].present?) }.compact
    "#{current_menu_path}#{"?#{query.to_query}" if query.any?}#pizza"
  end
end
