if order
  json.extract! order, :id, :comments, :stripe_receipt_url, :stripe_charge_amount
  # credits the order took from the balance; with a card charge too, a holiday
  # order paid with "Apply credits"
  json.credits_used order.credits_used
  # comp link dollars it spent (CompLink)
  json.comp_amount order.comp_amount
  json.items order.order_items.map do |order_item|
    json.extract! order_item, :item_id, :quantity, :day, :pickup_day_id, :paid_with_credits
    json.extract! order_item.pickup_day, :pickup_at
  end
else
  json.null!
end
