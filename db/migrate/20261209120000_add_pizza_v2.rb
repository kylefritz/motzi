# Pizza v2 (#489): Ezra's pizza-chef login, switching pizzas and toppings
# off for the night (86), topping stock per night or per week, vegan pies,
# and marking an order picked up.
class AddPizzaV2 < ActiveRecord::Migration[8.1]
  def up
    add_column :users, :pizza_chef, :boolean, default: false, null: false

    add_column :modifiers, :available, :boolean, default: true, null: false
    # nil: no limit (limit is ignored); "night": per pickup day; "week": the whole menu
    add_column :modifiers, :limit_period, :string

    add_column :menu_items, :available, :boolean, default: true, null: false
    add_column :items, :vegan, :boolean, default: false, null: false

    add_column :orders, :picked_up_at, :datetime

    # v1 marked a sold-out topping with a stock of 0; that's 86'd now
    execute "UPDATE modifiers SET available = false, \"limit\" = NULL WHERE \"limit\" = 0"
    # v1 toppings with a stock count were limited for the (single) night
    execute "UPDATE modifiers SET limit_period = 'night' WHERE \"limit\" IS NOT NULL"
  end

  def down
    remove_column :orders, :picked_up_at
    remove_column :items, :vegan
    remove_column :menu_items, :available
    remove_column :modifiers, :limit_period
    remove_column :modifiers, :available
    remove_column :users, :pizza_chef
  end
end
