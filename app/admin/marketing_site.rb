# Marketing Site: the bakers edit the words on motzibread.com's own pages
# (the banner on every page, Home, Our Process, How It Works, Contact Us)
# without a deploy. The words and their originals live in MarketingCopy;
# edits are stored in Setting.marketing_copy and show up right away.
ActiveAdmin.register_page "Marketing Site" do
  menu priority: 7, label: "Marketing Site"

  page_action :update, method: :patch do
    changed = MarketingCopy.update!(params.fetch(:copy, {}).permit(*MarketingCopy::BY_KEY.keys).to_h)
    names = changed.map { |key| MarketingCopy.block(key) }
                   .map { |b| "#{MarketingCopy::PAGES[b.page][:name].sub(/ \(.*\)/, '')}: #{b.label}" }
    notice = changed.empty? ? "Nothing changed." : "Saved. Live on the site now: #{names.to_sentence}."
    redirect_to admin_marketing_site_path, notice: notice
  end

  content title: "Marketing Site" do
    para "The words on motzibread.com. Change a box and press Save: it's live right away. " \
         "Empty a box to put back the original. Write **bold**, [words](https://…) for a link, " \
         "and start lines with \"- \" for a list.", class: "ms-intro"

    form action: admin_marketing_site_update_path, method: :post, class: "ms-form" do
      input type: :hidden, name: :_method, value: "patch"
      input type: :hidden, name: :authenticity_token, value: form_authenticity_token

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
