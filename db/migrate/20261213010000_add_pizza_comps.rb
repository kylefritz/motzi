# Comped pizza (on the house): an order nobody pays for, kept out of the
# chef's sales and payout. users.free_pizza lets a member comp their own
# pizza orders on the Pizza tab; the kitchen can comp an order for anyone.
class AddPizzaComps < ActiveRecord::Migration[8.1]
  def change
    add_column :orders, :comped, :boolean, default: false, null: false
    add_reference :orders, :comped_by, foreign_key: { to_table: :users }, null: true
    add_column :users, :free_pizza, :boolean, default: false, null: false
  end
end
