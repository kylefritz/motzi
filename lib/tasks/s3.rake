require Rails.root.join("lib/s3_blob_download").to_s

namespace :s3 do
  desc "Download Active Storage images from s3 into storage/"
  task download: :environment do
    download = S3BlobDownload.new
    keys = download.keys

    puts "Saving #{keys.size} s3 objects to local disk"
    bar = ProgressBar.new(keys.size)
    download.download(keys) { bar.increment! }
  end
end
