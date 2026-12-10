# Motzi's cut of a pizza week's sales, in percent (#489 accounting): the
# guest chef is paid the rest. Kept on each week so changing the rate later
# never changes what past weeks paid out. Existing pizza weeks get 10%.
class AddMotziCutPercentToMenus < ActiveRecord::Migration[8.1]
  def up
    add_column :menus, :motzi_cut_percent, :decimal, precision: 5, scale: 2
    execute "UPDATE menus SET motzi_cut_percent = 10 WHERE menu_type = 'preorder'"
  end

  def down
    remove_column :menus, :motzi_cut_percent
  end
end
