# Comp links: a dollar amount Ezra (pizza) or the bakery (admins) gives
# someone as a link, to trade with them. The recipient claims it with their
# email and spends it at checkout across orders until it's gone. What's left
# is the amount less its redemptions (one row per order that spent some), so
# cancelling an order gives its comp back on its own.
class CreateCompLinks < ActiveRecord::Migration[8.1]
  def change
    create_table :comp_links do |t|
      t.string :token, null: false
      # "pizza" (pre-order menus) or "bakery" (weekly and holiday menus)
      t.string :kind, null: false
      t.decimal :amount, precision: 8, scale: 2, null: false
      t.string :note
      t.string :recipient_name
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :claimed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :claimed_at
      t.datetime :cancelled_at
      t.timestamps
    end
    add_index :comp_links, :token, unique: true

    create_table :comp_redemptions do |t|
      t.references :comp_link, null: false, foreign_key: true
      t.references :order, null: false, foreign_key: { on_delete: :cascade }
      t.decimal :amount, precision: 8, scale: 2, null: false
      t.timestamps
    end

    # the comp dollars an order spent (the sum of its redemptions)
    add_column :orders, :comp_amount, :decimal, precision: 8, scale: 2, default: 0, null: false
  end
end
