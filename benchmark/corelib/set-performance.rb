# Benchmarks Set (opal/corelib/set.rb) over object/string elements at a
# fixed size. The Enumerable methods a Set answers are measured on
# Arrays in array-performance.rb. Destructive cases converge on the
# fresh per-case set (delete_if/keep_if answer no-change, add? answers
# nil for an existing element, compare_by_identity stays set after the
# first call); clear ends empty like the hash benchmark's.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/set-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/set-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['object elements', :object],
  ['string elements', :string],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  element = ->(i) { kind == :string ? i.to_s : Object.new }
  elements = (1..25).map(&element)
  others = (26..50).map(&element)
  {
    recv: Set.new(elements),
    twin: Set.new(elements),
    other: Set.new(others),
    fill: elements[0],
    missing: kind == :string ? 'missing' : Object.new,
  }
end

CASES = {
  '[]' => ->(s, g) { Set[g[:fill], g[:missing]] },
  '+' => ->(s, g) { s + g[:other] },
  '-' => ->(s, g) { s - g[:other] },
  '<<' => ->(s, g) { s << g[:missing]; s.delete(g[:missing]) },
  '<' => ->(s, g) { s < g[:other] },
  '<=' => ->(s, g) { s <= g[:twin] },
  '==' => ->(s, g) { s == g[:twin] },
  '>' => ->(s, g) { s > g[:other] },
  '>=' => ->(s, g) { s >= g[:twin] },
  'add' => ->(s, g) { s.add(g[:fill]) },
  'add?' => ->(s, g) { s.add?(g[:missing]); s.delete(g[:missing]) },
  'classify' => ->(s, g) { s.classify { |e| e.to_s[0].to_s } },
  'clear' => ->(s, g) { s.clear },
  'collect!' => ->(s, g) { s.collect! { |e| e } },
  'compare_by_identity' => ->(s, g) { s.compare_by_identity },
  'compare_by_identity?' => ->(s, g) { s.compare_by_identity? },
  'delete' => ->(s, g) { s.delete(g[:fill]); s.add(g[:fill]) },
  'delete?' => ->(s, g) { s.delete?(g[:missing]) },
  'delete_if' => ->(s, g) { s.delete_if { false } },
  'difference' => ->(s, g) { s.difference(g[:other]) },
  'disjoint?' => ->(s, g) { s.disjoint?(g[:other]) },
  'each' => ->(s, g) { s.each { |_e| nil } },
  'empty?' => ->(s, g) { s.empty? },
  'filter!' => ->(s, g) { s.filter! { true } },
  'include?' => ->(s, g) { s.include?(g[:fill]) },
  'intersect?' => ->(s, g) { s.intersect?(g[:other]) },
  'keep_if' => ->(s, g) { s.keep_if { true } },
  'length' => ->(s, g) { s.length },
  'map!' => ->(s, g) { s.map! { |e| e } },
  'member?' => ->(s, g) { s.member?(g[:fill]) },
  'merge' => ->(s, g) { s.merge(g[:other]) },
  'proper_subset?' => ->(s, g) { s.proper_subset?(g[:other]) },
  'proper_superset?' => ->(s, g) { s.proper_superset?(g[:other]) },
  'reject!' => ->(s, g) { s.reject! { false } },
  'replace' => ->(s, g) { s.replace(g[:twin]) },
  'select!' => ->(s, g) { s.select! { true } },
  'size' => ->(s, g) { s.size },
  'subset?' => ->(s, g) { s.subset?(g[:twin]) },
  'subtract' => ->(s, g) { s.subtract(g[:other]); s.merge(g[:other]) },
  'superset?' => ->(s, g) { s.superset?(g[:twin]) },
  'to_a' => ->(s, g) { s.to_a },
  'union' => ->(s, g) { s.union(g[:other]) },
  '|' => ->(s, g) { s | g[:other] }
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
puts "Set methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

