# Where EmailArchive keeps its Parquet files: the app's S3 bucket, under a
# private prefix (only s3://motzi/public/ is publicly readable). Uses the same
# credentials as Active Storage. Tests swap in EmailArchive::DirStore.
class EmailArchive::S3Store
  def initialize(bucket: "motzi", client: nil)
    @bucket = bucket
    @client = client
  end

  def keys(prefix)
    client.list_objects_v2(bucket: @bucket, prefix: "#{prefix}/").flat_map { |page| page.contents.map(&:key) }
  end

  def exists?(key) = !head(key).nil?
  def etag(key) = head(key)&.etag
  def size(key) = head(key)&.content_length

  def download(key, path)
    client.get_object(bucket: @bucket, key: key, response_target: path)
  end

  def upload(key, path)
    File.open(path, "rb") do |file|
      client.put_object(bucket: @bucket, key: key, body: file, content_type: "application/vnd.apache.parquet")
    end
  end

  private

  def head(key)
    client.head_object(bucket: @bucket, key: key)
  rescue Aws::S3::Errors::NotFound
    nil
  end

  def client
    @client ||= Aws::S3::Client.new(region: "us-east-1")
  end
end
