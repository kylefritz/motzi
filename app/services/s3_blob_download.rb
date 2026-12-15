require "aws-sdk-s3"

# Copies Active Storage blobs from the production bucket into the local Disk
# service's storage/ folder (bin/seed_local runs it as `rails s3:download`).
#
# Only Active Storage keys: 28 lowercase letters and digits at the bucket root.
# The bucket also holds things that must never be copied to a laptop:
# backups/postgres/*.dump (full pg_dumps, member data included),
# archive/ahoy_messages/*.parquet (the email log), public/ (PR screenshots)
# and variants/ (regenerated on demand).
class S3BlobDownload
  BUCKET = "motzi".freeze
  BLOB_KEY = /\A[a-z0-9]{28}\z/

  def self.blob_key?(key)
    BLOB_KEY.match?(key)
  end

  def initialize(client: Aws::S3::Client.new, root: Rails.root.join("storage"), bucket: BUCKET)
    @client = client
    @root = Pathname(root)
    @bucket = bucket
  end

  # Every blob key in the bucket; list_objects_v2 pages through all of them
  # (one call returns at most 1,000).
  def keys
    @client.list_objects_v2(bucket: @bucket).flat_map { |page| page.contents.map(&:key) }.select { |key| self.class.blob_key?(key) }
  end

  # Downloads each blob to storage/<k[0..1]>/<k[2..3]>/<key>, the Disk
  # service's layout. Yields after each one (for a progress bar).
  def download(keys = self.keys)
    keys.each do |key|
      raise ArgumentError, "not an Active Storage key: #{key.inspect}" unless self.class.blob_key?(key)

      dir = @root.join(key[0..1], key[2..3])
      dir.mkpath
      @client.get_object(response_target: dir.join(key).to_s, bucket: @bucket, key: key)
      yield key if block_given?
    end
  end
end
