ActiveAdmin.register PaperTrail::Version, as: "Version" do
  menu parent: "Advanced", priority: 8
  actions :index, :show
  config.sort_order = "id_desc"
  config.per_page = 50

  filter :item_type
  filter :item_id
  filter :event
  filter :whodunnit
  filter :created_at

  # Plain columns only: the generated index loaded each row's item (one query
  # per row, polymorphic) and printed every object's YAML (~450 KB a page).
  # The show page still has the full change.
  index do
    id_column
    column :item_type
    column :item_id
    column :event
    column :whodunnit
    column :created_at
  end
end
