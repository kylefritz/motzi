# An Active Storage URL ends in the blob's filename, so members could see an
# upload's own name ("pizza-imagev23.png"). Item now names new images after
# the item (Item.image_filename); this renames the ones already uploaded the
# same way. Only active_storage_blobs.filename changes: storage keys stay, so
# every file is still found. The original upload names are dropped. Safe to
# run again, and a no-op with no images.
class RenameItemImageFilenames < ActiveRecord::Migration[8.1]
  def up
    rows = select_rows(<<~SQL)
      SELECT blobs.id, blobs.filename, items.name
      FROM active_storage_attachments attachments
      JOIN active_storage_blobs blobs ON blobs.id = attachments.blob_id
      JOIN items ON items.id = attachments.record_id
      WHERE attachments.record_type = 'Item' AND attachments.name = 'image'
    SQL

    rows.each do |blob_id, filename, item_name|
      # the same rule as Item.image_filename, kept here so the migration
      # doesn't change if the model does
      base = item_name.to_s.parameterize.presence || "item"
      extension = File.extname(filename.to_s).delete_prefix(".").downcase
      neutral = extension.present? ? "#{base}.#{extension}" : base
      next if neutral == filename

      execute(sanitize([ "UPDATE active_storage_blobs SET filename = ? WHERE id = ?", neutral, blob_id ]))
    end
  end

  def down
    # the original upload names aren't kept; nothing to restore
  end

  private

  def sanitize(sql_and_binds)
    ActiveRecord::Base.sanitize_sql_array(sql_and_binds)
  end
end
