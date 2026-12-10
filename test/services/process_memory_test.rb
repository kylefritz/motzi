require "test_helper"

class ProcessMemoryTest < ActiveSupport::TestCase
  setup { @proc_root = Dir.mktmpdir("fake-proc") }
  teardown { FileUtils.remove_entry(@proc_root) }

  # Writes a fake /proc/<pid>/status like the Linux kernel's.
  def fake_process(pid, ppid:, rss_kb: nil)
    dir = File.join(@proc_root, pid.to_s)
    FileUtils.mkdir_p(dir)
    lines = [ "Name:\truby", "State:\tS (sleeping)", "Pid:\t#{pid}", "PPid:\t#{ppid}" ]
    lines << "VmRSS:\t  #{rss_kb} kB" if rss_kb
    lines << "Threads:\t5"
    File.write(File.join(dir, "status"), lines.join("\n") + "\n")
  end

  def no_ps = -> { flunk "should not fall back to ps when /proc is readable" }

  test "sums VmRSS over the root process and its descendants from /proc" do
    fake_process(1, ppid: 0, rss_kb: 900)            # container init, not ours
    fake_process(10, ppid: 1, rss_kb: 307_200)       # puma master (300MB)
    fake_process(11, ppid: 10, rss_kb: 204_800)      # puma worker (200MB)
    fake_process(12, ppid: 11, rss_kb: 10_240)       # something the worker spawned (10MB)
    fake_process(20, ppid: 1, rss_kb: 512_000)       # unrelated process
    fake_process(2, ppid: 0)                         # kernel thread, no VmRSS
    FileUtils.mkdir_p(File.join(@proc_root, "self")) # non-numeric entries are skipped

    snapshot = ProcessMemory.new(root_pid: 10, proc_root: @proc_root, ps: no_ps).snapshot

    assert_in_delta 510.0, snapshot.rss_mb, 0.01
    assert_equal 3, snapshot.process_count
    assert_equal 10, snapshot.root_pid
  end

  test "a process that exits between listing and reading is skipped" do
    fake_process(10, ppid: 1, rss_kb: 102_400)
    FileUtils.mkdir_p(File.join(@proc_root, "11")) # directory left, status gone

    snapshot = ProcessMemory.new(root_pid: 10, proc_root: @proc_root, ps: no_ps).snapshot

    assert_in_delta 100.0, snapshot.rss_mb, 0.01
    assert_equal 1, snapshot.process_count
  end

  test "falls back to ps when there's no /proc (macOS)" do
    ps_output = <<~PS
        1     0   1200
      500     1 256000
      501   500  51200
      777     1  99999
    PS

    snapshot = ProcessMemory.new(root_pid: 500, proc_root: File.join(@proc_root, "missing"), ps: -> { ps_output }).snapshot

    assert_in_delta 300.0, snapshot.rss_mb, 0.01
    assert_equal 2, snapshot.process_count
  end

  test "returns nil when neither /proc nor ps can see the process" do
    missing = File.join(@proc_root, "missing")

    assert_nil ProcessMemory.new(root_pid: 500, proc_root: missing, ps: -> { nil }).snapshot
    assert_nil ProcessMemory.new(root_pid: 500, proc_root: missing, ps: -> { "1 0 1200\n" }).snapshot
  end

  test "measures this process for real" do
    snapshot = ProcessMemory.new.snapshot

    assert snapshot, "expected /proc or ps to be available where tests run"
    assert_operator snapshot.rss_mb, :>, 10
    assert_operator snapshot.process_count, :>=, 1
  end

  test "threshold and sample count come from ENV with defaults" do
    with_env("MEMORY_WARN_MB" => nil, "MEMORY_WARN_SAMPLES" => nil) do
      assert_equal 1024.0, ProcessMemory.warn_mb
      assert_equal 3, ProcessMemory.warn_samples
    end
    with_env("MEMORY_WARN_MB" => "700", "MEMORY_WARN_SAMPLES" => "0") do
      assert_equal 700.0, ProcessMemory.warn_mb
      assert_equal 1, ProcessMemory.warn_samples, "at least one sample"
    end
  end

  test "label prefers Heroku's dyno, then Railway's service name" do
    with_env("DYNO" => "worker.1", "RAILWAY_SERVICE_NAME" => "motzi") { assert_equal "worker.1", ProcessMemory.label }
    with_env("DYNO" => nil, "RAILWAY_SERVICE_NAME" => "motzi") { assert_equal "motzi", ProcessMemory.label }
    with_env("DYNO" => nil, "RAILWAY_SERVICE_NAME" => nil) { assert_equal "app", ProcessMemory.label }
  end

  test "booted_at is set at boot" do
    assert_kind_of ActiveSupport::TimeWithZone, ProcessMemory.booted_at
    assert_operator ProcessMemory.booted_at, :<=, Time.current
  end

  private

  def with_env(vars)
    original = vars.keys.index_with { |k| ENV[k] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    original.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
