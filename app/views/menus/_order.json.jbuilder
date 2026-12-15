if order
  json.extract! order, :id, :comments, :stripe_receipt_url, :stripe_charge_amount
  # credits the order took from the balance; with a card charge too, a holiday
  # order paid with "Apply credits"
  json.credits_used order.credits_used
  order_items = order.order_items.to_a
  # one query for every item's pickup day, not one each
  ActiveRecord::Associations::Preloader.new(records: order_items, associations: :pickup_day).call
  json.items order_items.map do |order_item|
    json.extract! order_item, :item_id, :quantity, :day, :pickup_day_id, :paid_with_credits
    json.extract! order_item.pickup_day, :pickup_at
  end
else
  json.null!
end
