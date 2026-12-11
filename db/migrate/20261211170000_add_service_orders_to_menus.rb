# Pizza ordering during service (Ezra's ask): after a night's order deadline
# members may still book a time that starts at least `service_cutoff_minutes`
# from now, while `service_orders` is on. An order placed then can be changed
# until orders.service_edit_until (placed + `service_grace_minutes`), and the
# kitchen marks it seen (orders.kitchen_seen_at) so its NEW badge goes away.
class AddServiceOrdersToMenus < ActiveRecord::Migration[8.1]
  def change
    change_table :menus, bulk: true do |t|
      t.boolean :service_orders, default: false, null: false
      t.integer :service_grace_minutes, default: 2, null: false
      t.integer :service_cutoff_minutes, default: 5, null: false
      t.text :service_note, default: "Orders placed during pickup hours may need an extra 5-10 minutes. Thanks!"
    end

    change_table :orders, bulk: true do |t|
      t.datetime :service_edit_until
      t.datetime :kitchen_seen_at
    end
  end
end
