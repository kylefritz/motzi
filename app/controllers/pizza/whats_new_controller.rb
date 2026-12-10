# What's New for the pizza kitchen: the same list as /admin/whats_new, in the
# kitchen's own layout, with only the entries a pizza chef may read. A pizza
# chef never gets ActiveAdmin, so /admin/whats_new sends a chef here.
class Pizza::WhatsNewController < Pizza::BaseController
  def index
    @entries = WhatsNew.page_entries(current_user)
    WhatsNew.mark_seen!(current_user)
  end
end
