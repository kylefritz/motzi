# What PaperTrail records (the has_paper_trail options in each model) and
# what VersionPruner removes from history that was recorded before these
# rules. Kept in one place so the two agree.
#
# Kept: admin edits (menus, items, settings, pickup days, credit bundles),
# every change to an order or credit, and the create version of each order
# and credit item (User#credit_ledger reads it for "added by").
module VersionPolicy
  # Never written to versions: password and reset secrets, and Devise's
  # sign-in tracking (count, times, IP addresses), which changed on every
  # sign-in and made up half of all user versions.
  USER_SKIP = %w[
    encrypted_password reset_password_token reset_password_sent_at remember_created_at
    sign_in_count current_sign_in_at last_sign_in_at current_sign_in_ip last_sign_in_ip
  ].freeze
  USER_IGNORE = %w[preview_marketing].freeze

  # A change to only these doesn't create a version: checkout saves them a
  # moment after creating the order, and they're also on the order and in
  # Stripe. They still appear in later versions' snapshots.
  ORDER_IGNORE = %w[stripe_charge_id stripe_receipt_url stripe_charge_amount stripe_payment_intent_id].freeze

  # Rows created as part of something else that's versioned (an order's line
  # items, a menu's items and pickup days): only edits and deletes are
  # recorded, not the copy of each row as it was created.
  CHANGES_ONLY = %w[OrderItem OrderItemModifier MenuItem MenuItemPickupDay].freeze
  CHANGES_ONLY_EVENTS = %i[update destroy].freeze
end
