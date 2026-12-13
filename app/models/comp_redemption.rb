# Comp link dollars one order spent (CompLink.redeem!). Deleted with the
# order, which gives them back to the link.
class CompRedemption < ApplicationRecord
  belongs_to :comp_link
  belongs_to :order

  validates :amount, numericality: { greater_than: 0 }
end
