# Which pizza types (menu items) allow which modifier (#449).
class MenuItemModifier < ApplicationRecord
  belongs_to :menu_item
  belongs_to :modifier
end
