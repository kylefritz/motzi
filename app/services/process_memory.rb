# Resident memory (RSS) of this app's process tree: the current process plus
# every process descended from it. With SOLID_QUEUE_IN_PUMA (Railway) the job
# that calls this runs inside Puma, so the tree is Puma and any forked workers.
# Run under `bin/jobs` (development) it measures just that process tree.
#
# Linux reads /proc/<pid>/status (VmRSS, PPid). Elsewhere (macOS dev) it falls
# back to `ps`. Returns nil when neither is available, so callers skip the
# sample instead of recording a zero.
class ProcessMemory
  Snapshot = Data.define(:rss_mb, :process_count, :root_pid)

  # RSS of the whole tree above which memory is "high". Railway has no hard
  # quota like Heroku's 512MB; the estimate for Puma + Solid Queue in one
  # process is ~450–500MB, so the default leaves room for normal peaks.
  DEFAULT_WARN_MB = 1024
  # How many consecutive samples must be over the line before it's reported.
  DEFAULT_WARN_SAMPLES = 3

  def self.warn_mb
    ENV.fetch("MEMORY_WARN_MB", DEFAULT_WARN_MB).to_f
  end

  def self.warn_samples
    [ ENV.fetch("MEMORY_WARN_SAMPLES", DEFAULT_WARN_SAMPLES).to_i, 1 ].max
  end

  # Name for the series: the Railway service ("web"), or a generic "app".
  # DYNO comes first only so old Heroku series keep their names.
  def self.label
    ENV["DYNO"].presence || ENV["RAILWAY_SERVICE_NAME"].presence || "app"
  end

  # When this process booted. Set by config/initializers/process_boot_time.rb;
  # a new value between samples means the app restarted (deploy, crash, OOM kill).
  def self.booted_at
    Rails.application.config.x.process_booted_at
  end

  def initialize(root_pid: Process.pid, proc_root: "/proc", ps: method(:run_ps))
    @root_pid = root_pid
    @proc_root = proc_root
    @ps = ps
  end

  def snapshot
    table = proc_table || ps_table
    return nil if table.nil? || !table.key?(@root_pid)

    pids = tree_pids(table)
    rss_kb = pids.sum { |pid| table[pid][:rss_kb] }
    Snapshot.new(rss_mb: (rss_kb / 1024.0).round(1), process_count: pids.size, root_pid: @root_pid)
  end

  private

  # { pid => { ppid:, rss_kb: } } for every process, from /proc.
  def proc_table
    return nil unless File.directory?(File.join(@proc_root, @root_pid.to_s))

    Dir.children(@proc_root).grep(/\A\d+\z/).each_with_object({}) do |entry, table|
      status = File.read(File.join(@proc_root, entry, "status"))
      table[entry.to_i] = {
        ppid: status[/^PPid:\s+(\d+)/, 1].to_i,
        # Kernel threads have no VmRSS line.
        rss_kb: status[/^VmRSS:\s+(\d+)\s+kB/, 1].to_i
      }
    rescue Errno::ENOENT, Errno::ESRCH, Errno::EACCES
      next # the process exited (or isn't ours) between listing and reading
    end
  end

  # Same table from `ps` (macOS, or a Linux without /proc mounted).
  def ps_table
    output = @ps.call
    return nil if output.blank?

    output.each_line.each_with_object({}) do |line, table|
      pid, ppid, rss_kb = line.split.map { |v| Integer(v, exception: false) }
      next unless pid && ppid && rss_kb
      table[pid] = { ppid: ppid, rss_kb: rss_kb }
    end
  end

  def run_ps
    IO.popen([ "ps", "-A", "-o", "pid=,ppid=,rss=" ], err: File::NULL, &:read)
  rescue Errno::ENOENT
    nil
  end

  def tree_pids(table)
    children = Hash.new { |h, k| h[k] = [] }
    table.each { |pid, info| children[info[:ppid]] << pid unless pid == info[:ppid] }

    seen = []
    queue = [ @root_pid ]
    while (pid = queue.shift)
      next if seen.include?(pid)
      seen << pid
      queue.concat(children[pid])
    end
    seen
  end
end
