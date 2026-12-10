# Marketing pages the bakers edit on the page itself (#544). A row holds a
# page's sections (the built-in pages' own pieces plus added text, photo and
# button sections), whether it's hidden, and whether it's in the nav/footer.
# The four built-in pages have no row until someone edits them.
class CreateMarketingPages < ActiveRecord::Migration[8.1]
  def change
    create_table :marketing_pages do |t|
      t.string :slug, null: false
      t.string :title, null: false
      t.boolean :hidden, null: false, default: false
      t.boolean :show_in_nav, null: false, default: false
      t.boolean :show_in_footer, null: false, default: false
      # null: a built-in page still laid out the way the code has it
      t.jsonb :sections
      t.timestamps
    end
    add_index :marketing_pages, :slug, unique: true
  end
end
