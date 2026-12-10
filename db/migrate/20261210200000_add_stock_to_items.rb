# An item's stock (Maya, 12/10): how many there are to sell across every
# menu, e.g. the Dana Bechert cups. stock is the last count of the shelf, at
# stock_counted_from; shop sales since then are kept apart, and online orders
# since then are counted from order_items.
class AddStockToItems < ActiveRecord::Migration[8.1]
  def change
    add_column :items, :stock, :integer
    add_column :items, :stock_counted_from, :datetime
    add_column :items, :stock_sold_in_shop, :integer, default: 0, null: false
  end
end
