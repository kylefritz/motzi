class ApplicationController < ActionController::Base
  skip_before_action :verify_authenticity_token

  before_action :set_paper_trail_whodunnit
  before_action :authenticate_user!
  before_action :set_current_user
  before_action :push_gon
  before_action :configure_permitted_parameters, if: :devise_controller?

  protected

  def after_sign_in_path_for(resource)
    stored_location_for(resource) || "/menu"
  end

  def set_current_user
    Current.user = current_user
  end

  def user_for_paper_trail
    current_user&.id
  end

  def redirect_unless_user_is_admin!
    # used by active admin to keep out non-admins
    return if current_user&.is_admin?

    # a pizza chef who types /admin wants his kitchen; What's New has a
    # kitchen page of its own with the entries a chef may read
    if current_user&.pizza_chef? && request.path.start_with?("/admin")
      return redirect_to pizza_kitchen_whats_new_path if request.path.start_with?("/admin/whats_new")
      return redirect_to pizza_kitchen_path
    end

    logger.info "redirect_unless_user_is_admin: its NOT ok"
    redirect_to "/", alert: "you must be an admin"
  end

  def current_admin_user
    if session_user&.is_admin?
      session_user
    end
  end

  # Whoever signed in with a password. In UserHashidable controllers
  # (menu, orders, preorders...) current_user can be the member whose ?uid=
  # link was opened, and a menu-email link can be forwarded, so staff powers
  # (pizza previews, the marketing editor, Ask Kyle) come only from this.
  def session_user
    warden.authenticate(scope: :user)
  end
  helper_method :session_user

  # Ezra's pizza kitchen at /admin/pizza (#489): pizza chefs and admins. A
  # pizza chef never gets ActiveAdmin.
  def redirect_unless_pizza_kitchen!
    return if current_user&.pizza_kitchen_access?
    return authenticate_user! if current_user.blank?

    redirect_to "/", alert: "That page is for the pizza kitchen"
  end

  # Admins and pizza chefs: they see the Pizza tab before launch, can preview
  # any pizza week, and can order from one before its menu goes out. Only
  # admins get the other overrides (closed days, card cancels).
  def pizza_previewer?
    session_user&.pizza_kitchen_access? || false
  end

  # Pizza pre-orders (#449) are hidden until Setting.preorders_public, except
  # to pizza previewers.
  def preorders_visible?
    Setting.preorders_public? || pizza_previewer?
  end
  helper_method :preorders_visible?, :current_admin_user, :pizza_previewer?

  # The dot on the What's new menu item (admin tabs, the kitchen's tabs): an
  # entry this user can read is newer than their last visit.
  def whats_new_unseen?
    WhatsNew.unseen?(session_user)
  end
  helper_method :whats_new_unseen?

  # Admins edit the marketing pages on the page itself (#544)
  def marketing_editor?
    session_user&.is_admin? || false
  end

  # Admins and pizza chefs get the "Ask Kyle" button (ChangeRequest, #544)
  def change_request_sender?
    ChangeRequest.sender?(session_user)
  end
  helper_method :marketing_editor?, :change_request_sender?

  def push_gon
    gon.push({
      stripe_api_key: ENV["STRIPE_PUBLISHABLE_KEY"],
      js_tracking: Setting.shop.js_tracking
    })
  end

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up, keys: [ :first_name, :last_name, :email, :phone, :mailing_list, :receive_weekly_menu ])
  end
end
