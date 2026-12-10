# Which service sent each email (Ahoy::Message.provider enum: sendgrid 1,
# cloudflare 2). A smallint: 2 bytes a row.
#
# Every email before this migration went out through SendGrid (the Cloudflare
# backup never delivered one), so existing rows are backfilled as sendgrid. The
# backfill is the column default: on Postgres 11+ adding a column with a
# constant default only records the value in the catalog (attmissingval), so
# the ~330k existing rows read as 1 without rewriting the table. Dropping the
# default afterwards leaves them at 1 and makes new rows NULL (unknown) unless
# the delivery method records a provider.
class AddProviderToAhoyMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :ahoy_messages, :provider, :integer, limit: 2, default: 1
    change_column_default :ahoy_messages, :provider, from: 1, to: nil
  end
end
