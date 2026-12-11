# A holiday order can be paid partly with credits and partly by card: the
# lines a member's credits covered are marked here, and count against their
# balance even though the order has a card charge (Order#credits_used).
# Credit-only and card-only orders keep working from stripe_charge_amount
# alone, so existing rows default to false.
class AddPaidWithCreditsToOrderItems < ActiveRecord::Migration[8.1]
  def change
    add_column :order_items, :paid_with_credits, :boolean, default: false, null: false
  end
end
