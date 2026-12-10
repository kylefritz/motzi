# An item's stock (Maya, 12/10): how many there are to sell across every
# menu, e.g. the Dana Bechert cups. Counted from stock_counted_from, which is
# set whenever the stock is set (a restock starts the count again).
class AddStockToItems < ActiveRecord::Migration[8.1]
  def change
    add_column :items, :stock, :integer
    add_column :items, :stock_counted_from, :datetime
  end
end
