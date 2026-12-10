# frozen_string_literal: true

# What's New screenshots, behind the same audience check as their entry. The
# files sit outside public/ (config/whats_new/screenshots), so this is the only
# way to them; anything the reader can't see is a 404, the same as a file that
# doesn't exist. The pages themselves are app/admin/whats_new.rb (staff) and
# Pizza::WhatsNewController (pizza chefs).
class WhatsNewController < ApplicationController
  def screenshot
    entry = WhatsNew.find_visible(params[:key], role: WhatsNew.role_for(current_user))
    shot = entry&.screenshot(params[:file])
    return head :not_found unless shot

    response.headers["Cache-Control"] = "private, max-age=86400"
    send_data shot.bytes, type: "image/webp", disposition: "inline"
  end
end
