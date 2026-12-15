# The parent of Mission Control's controllers (/jobs; see
# config/initializers/mission_control_jobs.rb). ApplicationController skips
# the CSRF check for the member site; retry, discard and pause change jobs, so
# it's back on here, as for /admin. Its buttons (button_to) carry the token.
class MissionControlBaseController < ApplicationController
  protect_from_forgery with: :exception, prepend: true

  # routes.rb already mounts /jobs inside `authenticate :user, is_admin?`
  before_action :redirect_unless_user_is_admin!
end
