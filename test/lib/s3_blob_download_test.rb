require "test_helper"
require "s3_blob_download"

# bin/seed_local runs `rails s3:download`. The bucket holds more than Active
# Storage blobs now (pg_dump backups, the Parquet email archive), and the old
# task listed only the first 1,000 keys.
class S3BlobDownloadTest < ActiveSupport::TestCase
  BLOB_A = "a" * 28
  BLOB_B = "0123456789abcdefghijklmnopqr"
  BLOB_C = "zz9" + ("y" * 25)

  setup do
    @root = Pathname(Dir.mktmpdir("s3_blob_download"))
    @client = Aws::S3::Client.new(stub_responses: true)
    @client.stub_responses(:list_objects_v2, [
      { contents: [ { key: BLOB_A }, { key: "backups/postgres/2026-12-10.dump" }, { key: "public/pr/1.png" } ],
        is_truncated: true, next_continuation_token: "page-2" },
      { contents: [ { key: BLOB_B }, { key: "archive/ahoy_messages/2024.parquet" },
                    { key: "variants/#{BLOB_A}/abc" } ],
        is_truncated: true, next_continuation_token: "page-3" },
      { contents: [ { key: BLOB_C } ], is_truncated: false }
    ])
    @client.stub_responses(:get_object, body: "image bytes")
  end

  teardown { FileUtils.rm_rf(@root) }

  def download = S3BlobDownload.new(client: @client, root: @root)

  test "lists every page and keeps only Active Storage keys" do
    assert_equal [ BLOB_A, BLOB_B, BLOB_C ], download.keys
    assert_equal 3, @client.api_requests.count { |r| r[:operation_name] == :list_objects_v2 }
  end

  test "never downloads backups, the email archive, public/ or variants" do
    %w[backups/postgres/2026-12-10.dump archive/ahoy_messages/2024.parquet public/pr/1.png].each do |key|
      assert_not S3BlobDownload.blob_key?(key), key
    end
    assert_not S3BlobDownload.blob_key?("variants/#{BLOB_A}/abc")

    download.download
    fetched = @client.api_requests.select { |r| r[:operation_name] == :get_object }.map { |r| r[:params][:key] }
    assert_equal [ BLOB_A, BLOB_B, BLOB_C ], fetched
  end

  test "writes blobs in the Disk service's layout" do
    yielded = []
    download.download([ BLOB_B ]) { |key| yielded << key }

    assert_equal [ BLOB_B ], yielded
    assert_equal "image bytes", @root.join("01", "23", BLOB_B).read
  end

  test "refuses a key that isn't a blob" do
    assert_raises(ArgumentError) { download.download([ "backups/postgres/2026-12-10.dump" ]) }
    assert_empty @client.api_requests.select { |r| r[:operation_name] == :get_object }
  end
end
