ActiveAdmin.register OrderItem do
  # Order items change through the order (member edits and the admin order
  # page), never on their own. ActiveAdmin's generated new/edit form listed all
  # ~28k orders in a dropdown (a 1.3 MB page), so those pages are off.
  actions :all, except: [ :new, :create, :edit, :update ]
  menu false
end
