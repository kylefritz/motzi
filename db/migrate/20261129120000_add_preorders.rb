# Pizza pre-orders (#449): a menu that opens itself at a set time, pickup time
# slots with a capacity, a per-order cap, and toppings (modifiers) with stock.
class AddPreorders < ActiveRecord::Migration[8.1]
  def change
    add_column :menus, :opens_at, :datetime
    add_column :menus, :max_per_order, :integer

    add_column :pickup_days, :pickup_end_at, :datetime
    add_column :pickup_days, :slot_minutes, :integer
    add_column :pickup_days, :slot_capacity, :integer

    add_column :orders, :pickup_slot_at, :datetime
    # what the toppings were called at order time, for pickup lists and
    # emails without a query per line ("Pepperoni, Basil")
    add_column :order_items, :modifier_names, :string
    add_index :orders, [ :menu_id, :pickup_slot_at ]

    create_table :modifiers do |t|
      t.references :menu, null: false, foreign_key: true
      t.string :name, null: false
      t.decimal :price, precision: 8, scale: 2, default: "0.0", null: false
      t.integer :limit
      t.integer :sort_order
      t.timestamps
    end

    create_table :menu_item_modifiers do |t|
      t.references :menu_item, null: false, foreign_key: true
      t.references :modifier, null: false, foreign_key: true
      t.timestamps
    end
    add_index :menu_item_modifiers, [ :menu_item_id, :modifier_id ], unique: true

    create_table :order_item_modifiers do |t|
      t.references :order_item, null: false, foreign_key: true
      t.references :modifier, null: false, foreign_key: true
      t.decimal :price, precision: 8, scale: 2, null: false
      t.timestamps
    end
  end
end
