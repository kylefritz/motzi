class CreditBundle < ApplicationRecord
  has_paper_trail
  default_scope { order("sort_order asc, id asc") }
  validate :price_and_size
  # /subscribe divides by both (MarketingHelper#subscription_option)
  validates :credits, numericality: { only_integer: true, greater_than: 0 }
  # not numericality greater_than: Formtastic can't pick a min for a decimal
  # from it, and the admin form fails to render
  validate :breads_per_week_positive
  MAX_CREDITS = 200
  MAX_PRICE = 500

  def price_and_size
    if credits.present? && credits > MAX_CREDITS
      errors.add(:credits, "Let Kyle know if you want to sell more than #{MAX_CREDITS} credits")
    end
    if price.present? && price > MAX_PRICE
      errors.add(:price, "Let Kyle know if you want to sell more than $#{MAX_PRICE} worth of credits")
    end
  end

  def breads_per_week_positive
    errors.add(:breads_per_week, "must be more than 0") unless breads_per_week.to_d.positive?
  end

  def name_description
    [ name, description ].compact.join(", ")
  end
end
