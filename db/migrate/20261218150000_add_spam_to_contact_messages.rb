class AddSpamToContactMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :contact_messages, :spam, :boolean, default: false, null: false
    # Why it was flagged: "turnstile", "too_fast", "solicitation" (Clef).
    add_column :contact_messages, :spam_reasons, :string, array: true, default: [], null: false
    # Clef's probability that the message is a sales pitch; nil when it wasn't asked.
    add_column :contact_messages, :spam_score, :float
    # Set once the bakery has been emailed, so "Not spam" can't send it twice.
    add_column :contact_messages, :notified_at, :datetime
    add_index :contact_messages, :spam
    # Every message before this was emailed when it arrived.
    up_only { execute "UPDATE contact_messages SET notified_at = created_at" }
  end
end
