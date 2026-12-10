# When the user last opened What's New (/admin/whats_new or the pizza
# kitchen's What's new tab). The menu item shows a dot until they've seen the
# newest entry they're allowed to read.
class AddWhatsNewSeenAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :whats_new_seen_at, :datetime
  end
end
