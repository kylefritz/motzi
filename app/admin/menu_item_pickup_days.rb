ActiveAdmin.register MenuItemPickupDay do
  permit_params :menu_item_id, :pickup_day_id, :limit
  # The menu builder creates and updates these through create/update as JSON
  # (app/javascript/packs/builder/Builder.tsx). The generated HTML new/edit
  # forms listed every menu item ever (~7k options), so only those pages are off.
  actions :all, except: [ :new, :edit ]
  menu false
end
