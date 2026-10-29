# Benchmarks Struct (opal/corelib/struct.rb), positional and keyword_init
# classes, with three members. The Enumerable methods a Struct answers
# are measured on Arrays in array-performance.rb; define_struct_attribute
# and inherited are internal machinery.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/struct-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/struct-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['positional', :pos],
  ['keyword_init', :kw],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  klass = kind == :kw ? Struct.new(:a, :b, :c, keyword_init: true) : Struct.new(:a, :b, :c)
  {
    recv: kind == :kw ? klass.new(a: 1, b: 2, c: 3) : klass.new(1, 2, 3),
    twin: kind == :kw ? klass.new(a: 1, b: 2, c: 3) : klass.new(1, 2, 3),
    klass: klass,
  }
end

CASES = {
  '[]' => ->(s, g) { s[:a] },
  '[]=' => ->(s, g) { s[:a] = 1 },
  'dig' => ->(s, g) { s.dig(:a) },
  'each' => ->(s, g) { s.each { |_v| nil } },
  'each_pair' => ->(s, g) { s.each_pair { |_k, _v| nil } },
  'keyword_init?' => ->(s, g) { g[:klass].keyword_init? },
  'length' => ->(s, g) { s.length },
  'members' => ->(s, g) { s.members },
  'new' => ->(s, g) { g[:klass].keyword_init? ? g[:klass].new(a: 1, b: 2, c: 3) : g[:klass].new(1, 2, 3) },
  'size' => ->(s, g) { s.size },
  'to_a' => ->(s, g) { s.to_a },
  'to_h' => ->(s, g) { s.to_h },
  'values' => ->(s, g) { s.values },
  'values_at' => ->(s, g) { s.values_at(0, 2) }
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
puts "Struct methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

