ActiveAdmin.register MenuItem do
  permit_params :menu_id, :item_id, :subscriber, :marketplace, :pay_what_you_can, :sort_order, :limit_type, :weekly_limit
  # The menu builder edits these on the menu page (PATCH /admin/menu_items/:id.json).
  # Nothing links to an index of every menu item ever (it ran ~530 queries), so it's off.
  actions :all, except: [ :index ]
  config.batch_actions = false
  menu false

  breadcrumb do
    menu = resource.menu # nil on the new page
    [ link_to("Admin", admin_root_path), menu ? link_to(menu.name, admin_menu_path(menu)) : link_to("Menus", admin_menus_path) ]
  end

  # The generated form, with Cancel going back to the menu (the default goes
  # to the index, which is off).
  form do |f|
    f.semantic_errors
    f.inputs
    f.actions do
      f.action :submit
      f.cancel_link f.object.menu_id ? admin_menu_path(f.object.menu_id) : admin_menus_path
    end
  end

  controller do
    def destroy
      destroy! { admin_menu_path(resource.menu_id) }
    end
  end
end
