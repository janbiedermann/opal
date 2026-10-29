# Benchmarks Time (opal/corelib/time.rb) on a fixed receiver; the class
# methods build a new Time per call. _parse_offset is internal machinery.
# Time is boxed Ruby over JS numbers: allocations dominate.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/time-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/time-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['time', :plain],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  {
    recv: Time.at(1_730_000_000.5),
    other: Time.at(1_730_000_060.5),
    parts: [2024, 10, 27, 12, 0, 0],
  }
end

CASES = {
  '+' => ->(t, g) { t + 60 },
  '-' => ->(t, g) { t - g[:other] },
  'asctime' => ->(t, g) { t.asctime },
  'at' => ->(t, g) { Time.at(1_730_000_000) },
  'ctime' => ->(t, g) { t.ctime },
  'day' => ->(t, g) { t.day },
  'dst?' => ->(t, g) { t.dst? },
  'getgm' => ->(t, g) { t.getgm },
  'getutc' => ->(t, g) { t.getutc },
  'gmt?' => ->(t, g) { t.gmt? },
  'gmt_offset' => ->(t, g) { t.gmt_offset },
  'gmtime' => ->(t, g) { t.gmtime },
  'gmtoff' => ->(t, g) { t.gmtoff },
  'hour' => ->(t, g) { t.hour },
  'isdst' => ->(t, g) { t.isdst },
  'local' => ->(t, g) { Time.local(*g[:parts]) },
  'mday' => ->(t, g) { t.mday },
  'cweek_cyear' => ->(t, g) { t.cweek_cyear },
  'friday?' => ->(t, g) { t.friday? },
  'gm' => ->(t, g) { Time.gm(2024, 10, 27) },
  'min' => ->(t, g) { t.min },
  'monday?' => ->(t, g) { t.monday? },
  'mon' => ->(t, g) { t.mon },
  'month' => ->(t, g) { t.month },
  'mktime' => ->(t, g) { Time.mktime(2024, 10, 27, 12, 0, 0) },
  'new' => ->(t, g) { Time.new(2024, 10, 27, 12, 0, 0) },
  'nsec' => ->(t, g) { t.nsec },
  'now' => ->(t, g) { Time.now },
  'saturday?' => ->(t, g) { t.saturday? },
  'sec' => ->(t, g) { t.sec },
  'sunday?' => ->(t, g) { t.sunday? },
  'thursday?' => ->(t, g) { t.thursday? },
  'tuesday?' => ->(t, g) { t.tuesday? },
  'strftime' => ->(t, g) { t.strftime('%Y-%m-%d %H:%M:%S') },
  'succ' => ->(t, g) { t.succ },
  'to_a' => ->(t, g) { t.to_a },
  'to_f' => ->(t, g) { t.to_f },
  'to_i' => ->(t, g) { t.to_i },
  'tv_nsec' => ->(t, g) { t.tv_nsec },
  'tv_sec' => ->(t, g) { t.tv_sec },
  'tv_usec' => ->(t, g) { t.tv_usec },
  'usec' => ->(t, g) { t.usec },
  'utc' => ->(t, g) { Time.utc(2024, 10, 27) },
  'utc?' => ->(t, g) { t.utc? },
  'utc_offset' => ->(t, g) { t.utc_offset },
  'wednesday?' => ->(t, g) { t.wednesday? },
  'wday' => ->(t, g) { t.wday },
  'yday' => ->(t, g) { t.yday },
  'year' => ->(t, g) { t.year },
  'zone' => ->(t, g) { t.zone }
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
puts "Time methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

