# Places in a pickup time the pizza kitchen takes by hand: walk-ins sold on
# Square, and times closed to online orders. Not orders, so nothing that
# counts sales, labels or emails sees them.
class CreatePickupSlotHolds < ActiveRecord::Migration[8.1]
  def change
    create_table :pickup_slot_holds do |t|
      t.references :pickup_day, null: false, foreign_key: true, index: false
      t.datetime :slot_at, null: false
      t.integer :walk_ins, null: false, default: 0
      t.boolean :closed, null: false, default: false
      t.timestamps
    end
    add_index :pickup_slot_holds, [ :pickup_day_id, :slot_at ], unique: true
    add_check_constraint :pickup_slot_holds, "walk_ins >= 0", name: "pickup_slot_holds_walk_ins_not_negative"
  end
end
