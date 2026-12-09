# /pizza (#449): a link that stays the same every week, for the Instagram
# bio. It shows the next pre-order menu (Menu.current_preorder): "opens ..."
# before its opens_at, the order form while it's open, closed after its
# deadline. Orders are placed through OrdersController like any other.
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
      format.html
      format.json
    end
  end
end
