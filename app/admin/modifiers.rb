# Toppings for pre-order menus (#449), managed from the menu's page.
ActiveAdmin.register Modifier do
  menu false
  permit_params :menu_id, :name, :price, :limit, :sort_order, menu_item_ids: []
  actions :all, except: [ :index, :show ]

  form do |f|
    modifier = f.object
    modifier.menu ||= Menu.find_by(id: params.dig(:modifier, :menu_id))
    menu = modifier.menu

    f.semantic_errors(*f.object.errors.attribute_names)
    inputs do
      input :menu_id, as: :hidden
      li { para "Menu: #{menu&.name}" }
      input :name, placeholder: "Pepperoni"
      input :price, hint: "Added to the pizza's price. 0 for free."
      input :limit, label: "Stock", hint: "How many pizzas can have it tonight, across every pizza type. Blank for unlimited, 0 for sold out."
      input :sort_order
      if menu
        input :menu_items, as: :check_boxes, label: "Pizzas that can have it",
              collection: menu.sorted_menu_items(includes: :item).map { |mi| [ mi.item.name, mi.id ] }
      end
    end
    # no "Cancel" link: there's no toppings index, they live on the menu page
    f.actions { f.action :submit }
  end

  controller do
    def create
      create! { admin_menu_path(resource.menu_id, anchor: "preorder-setup") }
    end

    def update
      update! { admin_menu_path(resource.menu_id, anchor: "preorder-setup") }
    end

    # A topping someone has ordered can't be deleted (it's on their order);
    # set its stock to 0 instead.
    def destroy
      destroy! do |success, failure|
        success.html { redirect_to admin_menu_path(resource.menu_id, anchor: "preorder-setup") }
        failure.html do
          redirect_to admin_menu_path(resource.menu_id, anchor: "preorder-setup"),
                      alert: "#{resource.name} is on orders, so it can't be deleted. Set its stock to 0 instead."
        end
      end
    end
  end
end
