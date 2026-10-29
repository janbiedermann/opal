# Benchmarks the Math module functions (opal/corelib/math.rb) with float
# and integer arguments. float!/integer!/checked are the conversion
# helpers, not user-facing functions, and are not measured.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/math-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/math-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002

require 'corelib/math'


GROUPS = [
  ['float arguments', :float],
  ['integer arguments', :int],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  {
    recv: Math,
    f: 2.5,
    i: 5,
    g: kind == :float ? 1.5 : 3,
  }
end

CASES = {
  'acos' => ->(m, g) { Math.acos(0.5) },
  'acosh' => ->(m, g) { Math.acosh(1.5) },
  'asin' => ->(m, g) { Math.asin(0.5) },
  'asinh' => ->(m, g) { Math.asinh(1.5) },
  'atan' => ->(m, g) { Math.atan(1.5) },
  'atan2' => ->(m, g) { Math.atan2(1.5, 2.5) },
  'atanh' => ->(m, g) { Math.atanh(0.5) },
  'cbrt' => ->(m, g) { Math.cbrt(g[:g]) },
  'cos' => ->(m, g) { Math.cos(g[:g]) },
  'cosh' => ->(m, g) { Math.cosh(g[:g]) },
  'erf' => ->(m, g) { Math.erf(g[:g]) },
  'erfc' => ->(m, g) { Math.erfc(g[:g]) },
  'exp' => ->(m, g) { Math.exp(g[:g]) },
  'frexp' => ->(m, g) { Math.frexp(g[:g]) },
  'gamma' => ->(m, g) { Math.gamma(g[:g]) },
  'hypot' => ->(m, g) { Math.hypot(3.0, 4.0) },
  'ldexp' => ->(m, g) { Math.ldexp(g[:g], 3) },
  'lgamma' => ->(m, g) { Math.lgamma(g[:g]) },
  'log' => ->(m, g) { Math.log(g[:g]) },
  'log10' => ->(m, g) { Math.log10(g[:g]) },
  'log2' => ->(m, g) { Math.log2(g[:g]) },
  'sin' => ->(m, g) { Math.sin(g[:g]) },
  'sinh' => ->(m, g) { Math.sinh(g[:g]) },
  'sqrt' => ->(m, g) { Math.sqrt(g[:g]) },
  'tan' => ->(m, g) { Math.tan(g[:g]) },
  'tanh' => ->(m, g) { Math.tanh(g[:g]) }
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
puts "Math module functions, ns per call (#{summary}, best of #{TRIALS} trials)"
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

