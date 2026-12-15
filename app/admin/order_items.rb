ActiveAdmin.register OrderItem do
  # Order items change through the order (Order#update_items!: member edits
  # and the admin order page), never on their own, so only the show page is
  # left. The generated new/edit form listed all ~28k orders in a dropdown (a
  # 1.3 MB page), and the index (no link to it) ran ~780 queries.
  actions :show
  config.batch_actions = false
  menu false

  breadcrumb do
    [ link_to("Admin", admin_root_path), link_to("Order ##{resource.order_id}", admin_order_path(resource.order_id)) ]
  end
end
