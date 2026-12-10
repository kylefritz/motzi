# Marketing Site: the bakers edit the words on motzibread.com's own pages
# (the banner on every page, Home, Our Process, How It Works, Contact Us)
# without a deploy. The words and their originals live in MarketingCopy;
# edits are stored in Setting.marketing_copy and show up right away.
ActiveAdmin.register_page "Marketing Site" do
  menu priority: 7, label: "Marketing Site"

  page_action :update, method: :patch do
    # a "Put back the original" button sends its block's key as reset
    changed = MarketingCopy.update!(params.fetch(:copy, {}).permit(*MarketingCopy::BY_KEY.keys).to_h,
                                    Array(params[:reset]).map(&:to_s))
    names = changed.map { |key| MarketingCopy.block(key) }
                   .map { |b| "#{MarketingCopy::PAGES[b.page][:name].sub(/ \(.*\)/, '')}: #{b.label}" }
    notice = changed.empty? ? "Nothing changed." : "Saved. Live on the site now: #{names.to_sentence}."
    redirect_to admin_marketing_site_path, notice: notice
  end

  # A new page (#544): live right away (Hide takes it down), and it opens on
  # the site with the editor on
  page_action :create_page, method: :post do
    title = params[:title].to_s.strip
    slug = params[:slug].to_s.strip.downcase.delete_prefix("/").presence || title.parameterize
    page = MarketingPage.new(title: title, slug: slug,
                             show_in_nav: params[:show_in_nav] == "1", show_in_footer: params[:show_in_footer] == "1",
                             sections: MarketingPage.starter_sections(title))
    if page.save
      redirect_to "#{page.path}?edit=1"
    else
      redirect_to admin_marketing_site_path(anchor: "ms-pages"), alert: "Couldn't add that page: #{page.errors.full_messages.to_sentence}."
    end
  end

  # Hide or show a page, and put it in or take it out of the nav and footer
  page_action :update_page, method: :patch do
    page = MarketingPage.for(params[:slug]) or raise ActiveRecord::RecordNotFound
    attrs = params.permit(:hidden, :show_in_nav, :show_in_footer).to_h.transform_values { |v| v == "1" }
    if page.update(attrs)
      redirect_to admin_marketing_site_path(anchor: "ms-pages"), notice: "Saved “#{page.title}”."
    else
      redirect_to admin_marketing_site_path(anchor: "ms-pages"), alert: page.errors.full_messages.to_sentence
    end
  end

  # Put the site back to how it was before one save (MarketingHistory)
  page_action :restore, method: :post do
    what = MarketingHistory.restore!(params[:version_id])
    redirect_to admin_marketing_site_path(anchor: "ms-history"), notice: "Put #{what} back to how it was before that save."
  end

  content title: "Marketing Site" do
    para "To change a page, open it and press Edit page: you type right on the page, and add, move or remove " \
         "sections. This screen is for adding and hiding pages, undoing a save, and the same words as boxes.",
         class: "ms-intro"

    token = form_authenticity_token

    panel "Pages", id: "ms-pages", "data-whats-new": "marketing-pages" do
      table class: "ms-pages" do
        thead do
          tr do
            th "Page"
            th "Visitors"
            th "Links"
            th ""
          end
        end
        tbody do
          MarketingPage.all_pages.each do |page|
            tr id: "ms-page-#{page.slug}" do
              td do
                a page.title, href: "#{page.path}?edit=1"
                div page.path, class: "ms-path"
              end
              td page.hidden? ? "Hidden" : "Can see it"
              td [ ("nav" if page.show_in_nav?), ("footer" if page.show_in_footer?) ].compact.join(" + ").presence || "none"
              td class: "ms-page-actions" do
                a "Edit on the page", href: "#{page.path}?edit=1", class: "button"
                unless page.slug == "home"
                  form action: admin_marketing_site_update_page_path, method: :post do
                    input type: :hidden, name: :_method, value: "patch"
                    input type: :hidden, name: :authenticity_token, value: token
                    input type: :hidden, name: :slug, value: page.slug
                    input type: :hidden, name: :hidden, value: page.hidden? ? "0" : "1"
                    input type: :submit, value: page.hidden? ? "Show" : "Hide", class: "ms-quiet"
                  end
                  form action: admin_marketing_site_update_page_path, method: :post do
                    input type: :hidden, name: :_method, value: "patch"
                    input type: :hidden, name: :authenticity_token, value: token
                    input type: :hidden, name: :slug, value: page.slug
                    linked = page.show_in_nav? || page.show_in_footer?
                    input type: :hidden, name: :show_in_nav, value: linked ? "0" : "1"
                    input type: :hidden, name: :show_in_footer, value: linked ? "0" : "1"
                    input type: :submit, value: linked ? "Take out of nav" : "Put in nav", class: "ms-quiet"
                  end
                end
              end
            end
          end
        end
      end
      para "A hidden page shows “page not found” to visitors and leaves the nav and footer. Admins can still open and edit it.",
           class: "ms-hint"

      form action: admin_marketing_site_create_page_path, method: :post, class: "ms-new-page" do
        input type: :hidden, name: :authenticity_token, value: token
        h4 "Add a page"
        div class: "ms-new-page-fields" do
          label do
            text_node "Title"
            input type: :text, name: :title, required: true, maxlength: 80, placeholder: "Holiday Hours", class: "ms-input"
          end
          label do
            text_node "Address (motzibread.com/…)"
            input type: :text, name: :slug, maxlength: 60, placeholder: "holiday-hours", class: "ms-input",
                  pattern: "/?[a-z0-9]+(-[a-z0-9]+)*"
          end
          label class: "ms-check" do
            input type: :hidden, name: :show_in_nav, value: "0"
            input type: :checkbox, name: :show_in_nav, value: "1", checked: true
            text_node " In the top nav"
          end
          label class: "ms-check" do
            input type: :hidden, name: :show_in_footer, value: "0"
            input type: :checkbox, name: :show_in_footer, value: "1", checked: true
            text_node " In the footer"
          end
        end
        para "It's on the site as soon as you add it. Press Hide if you want to write it first.", class: "ms-hint"
        input type: :submit, value: "Add page", class: "am-btn"
      end
    end

    panel "History", id: "ms-history" do
      entries = MarketingHistory.entries
      if entries.empty?
        para "No saves yet.", class: "ms-hint"
      else
        table class: "ms-history" do
          thead do
            tr do
              th "When"
              th "Who"
              th "What changed"
              th ""
            end
          end
          tbody do
            entries.each do |entry|
              tr do
                td entry.at.in_time_zone.strftime("%b %-d, %-l:%M%P")
                td entry.who
                td entry.what
                td do
                  form action: admin_marketing_site_restore_path, method: :post do
                    input type: :hidden, name: :authenticity_token, value: token
                    input type: :hidden, name: :version_id, value: entry.id
                    input type: :submit, value: "Put back", class: "ms-quiet",
                          title: "Put this back to how it was before this save"
                  end
                end
              end
            end
          end
        end
        para "Put back returns the words or the page to how they were just before that save.", class: "ms-hint"
      end
    end

    h3 "The words, as boxes", class: "ms-boxes-title"
    para "Change a box and press Save: it's live right away. " \
         "An empty box shows nothing on the site; Put back the original brings the first words back. " \
         "Write **bold**, [words](https://…) for a link, " \
         "and start lines with \"- \" for a list.", class: "ms-intro"

    # "Put back the original" buttons submit this form, not the boxes form: a
    # submit button inside that one would be what Enter in a box presses
    form action: admin_marketing_site_update_path, method: :post, id: "ms-reset-form" do
      input type: :hidden, name: :_method, value: "patch"
      input type: :hidden, name: :authenticity_token, value: token
    end

    form action: admin_marketing_site_update_path, method: :post, class: "ms-form" do
      input type: :hidden, name: :_method, value: "patch"
      input type: :hidden, name: :authenticity_token, value: token

      MarketingCopy::PAGES.each do |page, info|
        whats_new = { "banner" => { "data-whats-new": "marketing-site" }, "checkout" => { "data-whats-new": "marketing-checkout" } }.fetch(page, {})
        panel info[:name], id: "ms-#{page}", **whats_new do
          para class: "ms-page-link" do
            a "View page →", href: info[:path], target: "_blank", rel: "noopener"
          end
          MarketingCopy.blocks_for(page).each do |block|
            edited = MarketingCopy.edited?(block.key)
            div class: "ms-block#{' ms-edited' if edited}", id: "ms-block-#{block.key}" do
              label for: "copy_#{block.key}" do
                text_node block.label
                span "Edited", class: "ms-tag" if edited
              end
              text = MarketingCopy.text(block.key)
              if block.kind == :line && text.length <= 60
                input type: :text, id: "copy_#{block.key}", name: "copy[#{block.key}]", value: text, class: "ms-input"
              else
                rows = block.kind == :line ? 2 : (text.lines.size + 1).clamp(3, 14)
                textarea text, id: "copy_#{block.key}", name: "copy[#{block.key}]", rows: rows, class: "ms-input"
              end
              para block.hint, class: "ms-hint" if block.hint
              if edited
                button "Put back the original", type: :submit, form: "ms-reset-form", name: "reset[]", value: block.key, class: "ms-reset",
                                                title: "Show the original words again"
                details class: "ms-original" do
                  summary "Original"
                  pre block.original
                end
              end
            end
          end
        end
      end

      div class: "ms-actions" do
        input type: :submit, value: "Save", class: "am-btn"
      end
    end
  end
end
