module UserHashidable
  extend ActiveSupport::Concern

  included do
    skip_before_action :authenticate_user!

    # we're going to change the definition of current_user
    # rename current_user to devise_user
    alias_method :devise_user, :current_user

    protected

    def current_user
      hashid_user || devise_user
    end

    def current_admin_user
      if devise_user&.is_admin?
        devise_user
      end
    end

    # An admin acting through a member's ?uid= link ("Order for" in the admin)
    # is the one making the change, so record them as whodunnit, not the member.
    def user_for_paper_trail
      (current_admin_user || current_user)&.id
    end

    def require_hashid_user_or_devise_user!
      # the hashid is a login token (filtered as uid), so only the id is logged
      logger.info "found user_id=#{hashid_user.id} by hashid" if hashid_user

      unless current_user
        logger.info "womp no hashid; redirecting to login"
        authenticate_user!
      end
    end

    def hashid
      params[:uid]
    end

    # Memoized, a miss too, so a request sees one record: EmailPreferencesController#update
    # reads the errors off the user it just updated.
    def hashid_user
      return @hashid_user if defined?(@hashid_user)

      @hashid_user = (User.find_by_hashid(hashid) if hashid)
    end
  end
end
