ActiveAdmin.register_page "Cache" do
  menu parent: "Advanced", priority: 1

  # Delete a single cache entry
  page_action :delete_entry, method: :post do
    key = params[:cache_key].to_s
    Rails.cache.delete(key)
    redirect_to admin_cache_path, notice: "Deleted '#{key}'."
  end

  # Clear entire cache
  page_action :clear_all, method: :post do
    Rails.cache.clear
    redirect_to admin_cache_path, notice: "Cache cleared."
  end

  content title: "Cache" do
    # Solid Cache is the store everywhere but test (a null store there)
    entries = SolidCache::Entry.order(created_at: :desc).page(params[:page]).per(25)

    # Toolbar: count + actions
    div class: "cache-toolbar" do
      div class: "cache-toolbar-left" do
        span "#{entries.total_count} entries", class: "cache-count"
      end
      div class: "cache-toolbar-right" do
        text_node button_to("Clear All",
                           admin_cache_clear_all_path,
                           method: :post,
                           class: "cache-clear-btn",
                           data: { confirm: "This will flush ALL cached data including framework caches. Are you sure?" })
      end
    end

    if entries.any?
      table class: "cache-table" do
        thead do
          tr do
            th "Key"
            th "Value"
            th "Size"
            th "Created"
            th ""
          end
        end
        tbody do
          entries.each do |entry|
            display_key = entry.key

            # Read value through cache API for proper deserialization
            cached_value = begin
              val = Rails.cache.read(display_key)
              val.nil? ? "(nil)" : val.inspect.truncate(100)
            rescue => e
              "(error: #{e.message.truncate(50)})"
            end

            tr do
              td class: "cache-key" do
                code display_key
              end
              td class: "cache-value" do
                span cached_value
              end
              td class: "cache-size" do
                span number_to_human_size(entry.byte_size)
              end
              td class: "cache-time" do
                span(entry.created_at ? time_ago_in_words(entry.created_at) + " ago" : "—")
              end
              td class: "cache-actions" do
                text_node button_to("Delete",
                                   admin_cache_delete_entry_path(cache_key: display_key),
                                   method: :post,
                                   class: "cache-delete-btn",
                                   data: { confirm: "Delete '#{display_key}'?" })
              end
            end
          end
        end
      end

      # Pagination
      div class: "cache-pagination" do
        text_node paginate(entries)
      end
    else
      div class: "cache-empty" do
        para "No cache entries."
      end
    end
  end
end
