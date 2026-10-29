# Benchmarks Enumerator (opal/corelib/enumerator.rb) over an Array#each,
# plus the Enumerator::Lazy chain operations. feed is not benchmarked:
# Opal raises NotImplementedError for it. next/next_values/peek run on
# the case's own enumerator and rewind in the call to stay stable; the
# lazy cases materialize with to_a so they measure the chain's work.
# The Enumerable methods an Enumerator answers are measured on Arrays
# in array-performance.rb.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/enumerator-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/enumerator-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['enumerator', :each],
  ['lazy', :lazy],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  array = (1 .. 25).to_a
  {
    recv: kind == :lazy ? array.lazy : array.each,
    array: array,
  }
end

CASES = {
  '+' => ->(e, g) { (g[:array].each + g[:array].each).to_a },
  'each' => ->(e, g) { e.each { |_x| nil } },
  'each_with_index' => ->(e, g) { e.each_with_index { |_x, _i| nil } },
  'for' => ->(e, g) { Enumerator.for(g[:array]) },
  'lazy filter' => ->(e, g) { e.filter { |x| x.even? }.to_a },
  'lazy map' => ->(e, g) { e.map { |x| x }.to_a },
  'lazy select' => ->(e, g) { e.select { |x| x.even? }.to_a },
  'lazy take' => ->(e, g) { e.take(5).to_a },
  'next' => ->(e, g) { e.next; e.rewind },
  'next_values' => ->(e, g) { e.next_values; e.rewind },
  'peek' => ->(e, g) { e.peek },
  'peek_values' => ->(e, g) { e.peek_values },
  'rewind' => ->(e, g) { e.rewind },
  'size' => ->(e, g) { e.size },
  'with_index' => ->(e, g) { e.with_index { |_x, _i| nil } },
  'with_object' => ->(e, g) { e.with_object([]) { |_x, o| o } }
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
puts "Enumerator methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

