# A local folder with the same interface as EmailArchive::S3Store, for tests
# and for trying the archive locally without S3.
class EmailArchive::DirStore
  def initialize(root)
    @root = Pathname.new(root)
  end

  def keys(prefix)
    Dir.glob(@root.join(prefix, "**/*")).select { |f| File.file?(f) }.map { |f| Pathname.new(f).relative_path_from(@root).to_s }
  end

  def exists?(key) = @root.join(key).file?
  def etag(key) = (Digest::MD5.file(@root.join(key)).hexdigest if exists?(key))
  def size(key) = (@root.join(key).size if exists?(key))

  def download(key, path)
    FileUtils.cp(@root.join(key), path)
  end

  def upload(key, path)
    FileUtils.mkdir_p(@root.join(key).dirname)
    FileUtils.cp(path, @root.join(key))
  end
end
