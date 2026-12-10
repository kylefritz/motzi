# "Ask Kyle to change something" (#544): a note an admin or pizza chef sends
# from any page they use, with pins and a picture of what they marked, and
# the reply shown under it. The picture is an Active Storage attachment.
class CreateChangeRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :change_requests do |t|
      t.references :user, null: false, foreign_key: true
      t.string :page, null: false   # the path it was sent from, e.g. /admin/pizza
      t.string :link                # full link back to that view
      t.text :body, null: false, default: ""
      t.string :view                # scroll position "x,y"
      t.string :viewport            # "390x844"
      t.jsonb :pins, null: false, default: []
      t.integer :strokes, null: false, default: 0
      t.string :status, null: false, default: "open"
      t.text :reply
      t.datetime :replied_at
      t.timestamps
    end
    add_index :change_requests, [ :status, :created_at ]
    add_index :change_requests, [ :page, :created_at ]
  end
end
