# Benchmarks the implemented non-destructive methods of File, FileTest,
# Dir, Process and ENV (opal/corelib/file.rb, file_test.rb, dir.rb,
# process.rb, env.rb) - the path operations are pure string work, the
# rest run through the node platform's fs/syscall calls, so those cases
# measure the platform call as much as Opal's dispatch. The mutating
# filesystem operations (mkdir, unlink, chmod, truncate...), the fd/IO
# instances, the process spawners (fork, spawn, exec, wait) and the
# chdir-family are not benchmarked: they change the machine. It writes
# tmp/bench_io_fixture.txt and tmp/bench_io_dir/ at startup for the
# stat/read cases. Process.clock_gettime is the runner's own clock -
# measuring it calibrates the harness's floor.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/file-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/file-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002

require 'corelib/file'
require 'corelib/file_test'
File.write('tmp/bench_io_fixture.txt', "bench fixture\nsecond line\n")
begin
  Dir.mkdir('tmp/bench_io_dir')
rescue SystemCallError
  nil
end
File.write('tmp/bench_io_dir/a.txt', 'a')
File.write('tmp/bench_io_dir/b.txt', 'b')


GROUPS = [
  ['filesystem and system calls', :plain],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  {
    recv: File,
    path: 'tmp/bench_io_fixture.txt',
    other: 'tmp/bench_io_dir/a.txt',
    dir: 'tmp/bench_io_dir',
  }
end

CASES = {
  # File path operations (pure) and stat-based predicates
  'basename' => ->(f, g) { File.basename(g[:path]) },
  'dirname' => ->(f, g) { File.dirname(g[:path]) },
  'exist?' => ->(f, g) { File.exist?(g[:path]) },
  'expand_path' => ->(f, g) { File.expand_path(g[:path]) },
  'extname' => ->(f, g) { File.extname(g[:path]) },
  'join' => ->(f, g) { File.join('tmp', 'bench_io_dir', 'a.txt') },
  'lstat' => ->(f, g) { File.lstat(g[:path]) },
  'stat' => ->(f, g) { File.stat(g[:path]) },
  'split' => ->(f, g) { File.split(g[:path]) },
  # File class methods from the corelib File/FileTest lists
  'absolute_path' => ->(f, g) { File.absolute_path(g[:path]) },
  'absolute_path?' => ->(f, g) { File.absolute_path?(g[:path]) },
  'atime' => ->(f, g) { File.atime(g[:path]) },
  'birthtime' => ->(f, g) { File.birthtime(g[:path]) },
  'blockdev?' => ->(f, g) { FileTest.blockdev?(g[:path]) },
  'chardev?' => ->(f, g) { FileTest.chardev?(g[:path]) },
  'ctime' => ->(f, g) { File.ctime(g[:path]) },
  'directory?' => ->(f, g) { FileTest.directory?(g[:dir]) },
  'empty?' => ->(f, g) { FileTest.empty?(g[:path]) },
  'executable?' => ->(f, g) { FileTest.executable?(g[:path]) },
  'executable_real?' => ->(f, g) { FileTest.executable_real?(g[:path]) },
  'file?' => ->(f, g) { FileTest.file?(g[:path]) },
  'fnmatch' => ->(f, g) { File.fnmatch('*.txt', g[:path]) },
  'fnmatch?' => ->(f, g) { File.fnmatch?('bench_*', g[:path]) },
  'ftype' => ->(f, g) { File.ftype(g[:path]) },
  'grpowned?' => ->(f, g) { FileTest.grpowned?(g[:path]) },
  'identical?' => ->(f, g) { File.identical?(g[:path], g[:path]) },
  'mtime' => ->(f, g) { File.mtime(g[:path]) },
  'owned?' => ->(f, g) { FileTest.owned?(g[:path]) },
  'path' => ->(f, g) { File.path(g[:path]) },
  'pipe?' => ->(f, g) { FileTest.pipe?(g[:path]) },
  'read' => ->(f, g) { File.read(g[:path]) },
  'readable?' => ->(f, g) { FileTest.readable?(g[:path]) },
  'readable_real?' => ->(f, g) { FileTest.readable_real?(g[:path]) },
  'readlines' => ->(f, g) { File.readlines(g[:path]) },
  'realdirpath' => ->(f, g) { File.realdirpath(g[:path]) },
  'realpath' => ->(f, g) { File.realpath(g[:path]) },
  'setgid?' => ->(f, g) { FileTest.setgid?(g[:path]) },
  'setuid?' => ->(f, g) { FileTest.setuid?(g[:path]) },
  'size' => ->(f, g) { FileTest.size(g[:path]) },
  'size?' => ->(f, g) { FileTest.size?(g[:path]) },
  'socket?' => ->(f, g) { FileTest.socket?(g[:path]) },
  'sticky?' => ->(f, g) { FileTest.sticky?(g[:path]) },
  'symlink?' => ->(f, g) { FileTest.symlink?(g[:path]) },
  'umask' => ->(f, g) { File.umask },
  'world_readable?' => ->(f, g) { FileTest.world_readable?(g[:path]) },
  'world_writable?' => ->(f, g) { FileTest.world_writable?(g[:path]) },
  'writable?' => ->(f, g) { FileTest.writable?(g[:path]) },
  'writable_real?' => ->(f, g) { FileTest.writable_real?(g[:path]) },
  'zero?' => ->(f, g) { FileTest.zero?(g[:path]) },
  'write' => ->(f, g) { File.write(g[:other], 'a') },
  # Dir (class methods)
  'children' => ->(f, g) { Dir.children(g[:dir]) },
  'each_child' => ->(f, g) { Dir.each_child(g[:dir]) { |_e| nil } },
  'empty?(dir)' => ->(f, g) { Dir.empty?(g[:dir]) },
  'entries' => ->(f, g) { Dir.entries(g[:dir]) },
  'foreach' => ->(f, g) { Dir.foreach(g[:dir]) { |_e| nil } },
  'getwd' => ->(f, g) { Dir.getwd },
  'glob' => ->(f, g) { Dir.glob('*.txt', base: 'tmp/bench_io_dir') },
  'home' => ->(f, g) { Dir.home },
  'pwd' => ->(f, g) { Dir.pwd },
  # Process (read-only calls)
  'argv0' => ->(f, g) { Process.argv0 },
  'clock_getres' => ->(f, g) { Process.clock_getres(Process::CLOCK_MONOTONIC) },
  'clock_gettime' => ->(f, g) { Process.clock_gettime(Process::CLOCK_MONOTONIC) },
  'egid' => ->(f, g) { Process.egid },
  'getpgid' => ->(f, g) { Process.getpgid(Process.pid) },
  'getpgrp' => ->(f, g) { Process.getpgrp },
  'getpriority' => ->(f, g) { Process.getpriority(Process::PRIO_PROCESS, 0) },
  'getrlimit' => ->(f, g) { Process.getrlimit(Process::RLIMIT_NOFILE) },
  'getsid' => ->(f, g) { Process.getsid(0) },
  'euid' => ->(f, g) { Process.euid },
  'gid' => ->(f, g) { Process.gid },
  'groups' => ->(f, g) { Process.groups },
  'last_status' => ->(f, g) { Process.last_status },
  'maxgroups' => ->(f, g) { Process.maxgroups },
  'pid' => ->(f, g) { Process.pid },
  'ppid' => ->(f, g) { Process.ppid },
  'times' => ->(f, g) { Process.times },
  'uid' => ->(f, g) { Process.uid },
  # ENV
  '[]' => ->(f, g) { ENV['PATH'] },
  '[]=' => ->(f, g) { ENV['BENCH_ENV_VAR'] = 'x'; ENV.delete('BENCH_ENV_VAR') },
  'each' => ->(f, g) { ENV.each { |_kv| nil } },
  'fetch' => ->(f, g) { ENV.fetch('PATH') },
  'include?' => ->(f, g) { ENV.include?('PATH') },
  'keys' => ->(f, g) { ENV.keys },
  'member?' => ->(f, g) { ENV.member?('PATH') },
  'size(env)' => ->(f, g) { ENV.size },
  'to_a' => ->(f, g) { ENV.to_a },
  'to_h' => ->(f, g) { ENV.to_h },
  'values' => ->(f, g) { ENV.values },
  'assoc' => ->(f, g) { ENV.assoc('PATH') },
  'each_key' => ->(f, g) { ENV.each_key { |_k| nil } },
  'each_pair' => ->(f, g) { ENV.each_pair { |_k, _v| nil } },
  'each_value' => ->(f, g) { ENV.each_value { |_v| nil } },
  'has_key?' => ->(f, g) { ENV.has_key?('PATH') },
  'has_value?' => ->(f, g) { ENV.has_value?(ENV['PATH']) },
  'key?' => ->(f, g) { ENV.key?('PATH') },
  'rassoc' => ->(f, g) { ENV.rassoc(ENV['PATH']) },
  'rehash' => ->(f, g) { ENV.rehash },
  'slice' => ->(f, g) { ENV.slice('PATH') },
  'store' => ->(f, g) { ENV.store('BENCH_ENV_VAR', 'x'); ENV.delete('BENCH_ENV_VAR') },
  'to_hash' => ->(f, g) { ENV.to_hash },
  'value?' => ->(f, g) { ENV.value?(ENV['PATH']) },
  'values_at' => ->(f, g) { ENV.values_at('PATH') },
  'length' => ->(f, g) { ENV.length },
  'inspect' => ->(f, g) { ENV.inspect }
}

def warm(receiver, arguments, callable)
  calls = 0
  stable = 0
  previous = nil
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  while calls < WARMUP_MAX_CALLS &&
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started < WARMUP_MAX_SECONDS
    # A batch is as many calls as the last rate says it takes to last
    # WARMUP_BATCH_SECONDS, so every batch is measurable and the rate of the
    # next one can be compared with the rate of this one.
    rate = previous || 0.000_001
    batch = (WARMUP_BATCH_SECONDS / rate).ceil
    batch = 100 if batch < 100
    batch = 1_000_000 if batch > 1_000_000
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    batch.times { callable.call(receiver, arguments) }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    calls += batch
    current = elapsed / batch
    stable = (previous && previous > 0 && (previous - current).abs / previous < WARMUP_STABLE_RATIO) ? stable + 1 : 0
    previous = current
    break if stable >= WARMUP_STABLE_TRIALS && calls >= WARMUP_MIN_CALLS
  end
  calls
end

def measure(receiver, arguments, case_callable)
  warmups = warm(receiver, arguments, case_callable)
  best = nil
  TRIALS.times do
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    case_callable.call(receiver, arguments)
    estimate = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    iterations = (TRIAL_SECONDS / (estimate > 0 ? estimate : 1e-9)).ceil
    iterations = 1 if iterations < 1
    iterations = 1_000_000 if iterations > 1_000_000
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    iterations.times { case_callable.call(receiver, arguments) }
    elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) / iterations
    best = elapsed if best.nil? || elapsed < best
  end
  [best * 1_000_000_000, warmups]
end

methods = ENV['METHODS'].to_s != '' ? ENV['METHODS'].split(',') : nil
names = methods || CASES.keys.sort
results = {}
warmup_counts = []
GROUPS.each do |label, kind|
  arguments = build_arguments(kind)
  names.each do |name|
    callable = CASES[name]
    next unless callable
    value = begin
      # a fresh receiver set per case: the destructive cases must not eat
      # the shared state
      arguments = build_arguments(kind)
      elapsed, warmups = measure(arguments[:recv], arguments, callable)
      warmup_counts << warmups
      format('%.1f', elapsed)
    rescue StandardError, NotImplementedError
      'n/a'
    end
    results[[name, label]] = value
  end
end

warmup_counts.sort!
summary = warmup_counts.empty? ? '' : format('warm-up: %s calls (%s to %s per measurement)',
  warmup_counts[warmup_counts.length / 2], warmup_counts[0], warmup_counts[-1])
puts "File/FileTest/Dir/Process/ENV methods, ns per call (#{summary}, best of #{TRIALS} trials)"
GROUPS.each do |label, _kind|
  puts
  puts "#{label}:"
  puts 'method         ns'
  puts '------ ----------'
  names.each do |name|
    next unless CASES[name]
    row = results[[name, label]] ? [name.ljust(22)] : nil
    next unless row
    row << results[[name, label]].rjust(10)
    puts row.join(' ')
  end
end

