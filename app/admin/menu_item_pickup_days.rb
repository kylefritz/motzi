ActiveAdmin.register MenuItemPickupDay do
  permit_params :menu_item_id, :pickup_day_id, :limit
  # The menu builder creates and updates these through create/update as JSON
  # (app/javascript/packs/builder/Builder.tsx). The generated HTML new/edit
  # forms listed every menu item ever (~7k options), and nothing links to the
  # index (it ran ~515 queries), so those pages are off.
  actions :all, except: [ :index, :new, :edit ]
  config.batch_actions = false
  menu false

  breadcrumb do
    menu = resource.menu_item.menu
    [ link_to("Admin", admin_root_path), link_to(menu.name, admin_menu_path(menu)) ]
  end

  controller do
    def destroy
      destroy! { admin_menu_path(resource.menu_item.menu_id) }
    end
  end
end
