# What's New (/admin/whats_new): what shipped, newest first, from
# config/whats_new.yml (WhatsNew). Each entry's "Show me" lands on the feature
# with it pulsing (lib/whatsNewHighlight.ts). Staff read every entry; a pizza
# chef is sent to the kitchen's own page (Pizza::WhatsNewController), which
# shows the entries for chefs. The tab shows a dot until you've seen the
# newest entry.
ActiveAdmin.register_page "Whats New" do
  menu priority: 101,
       label: proc {
         dot = whats_new_unseen? ? tag.span("", class: "whats-new-dot", title: "New since your last visit") : "".html_safe
         safe_join([ "What's new", dot ])
       },
       html_options: { "data-whats-new": "whats-new-menu" }

  controller do
    before_action :mark_whats_new_seen, only: :index

    private

    # Before the page renders, so the tab's dot is gone once you're here.
    def mark_whats_new_seen
      WhatsNew.mark_seen!(current_user)
    end
  end

  content title: "What's new" do
    render partial: "whats_new/entries", locals: { entries: WhatsNew.page_entries(current_user) }
  end
end
