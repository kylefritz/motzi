# A negative or zero quantity would mint credits (the balance sums
# quantity * credits) and slip under every limit. OrdersController rejects
# them; this keeps them out of the table whatever writes to it.
class AddPositiveQuantityCheckToOrderItems < ActiveRecord::Migration[8.1]
  def change
    add_check_constraint :order_items, "quantity > 0", name: "order_items_quantity_positive"
  end
end
