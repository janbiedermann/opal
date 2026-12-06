# Benchmarks Proc (opal/corelib/proc.rb), Method and UnboundMethod
# (opal/corelib/method.rb). ruby2_keywords (a flag setter) is skipped.
# The composition operators (<<, >>) build a new proc every call.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/proc-method-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/proc-method-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002

class BenchMethod1
  def bench(x)
    x
  end
end



GROUPS = [
  ['proc', :proc],
  ['lambda', :lambda],
  ['method', :method],
  ['unbound method', :unbound],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  {
    recv: kind == :proc ? proc { |x| x } : kind == :lambda ? ->(x) { x } :
      kind == :method ? BenchMethod1.new.method(:bench) : BenchMethod1.instance_method(:bench),
    other: proc { |x| x },
    bound: kind == :unbound ? BenchMethod1.new : 'x',
  }
end

CASES = {
  '[]' => ->(p, g) { p[1] },
  '<<' => ->(p, g) { p << g[:other] },
  '>>' => ->(p, g) { p >> g[:other] },
  'arity' => ->(p, g) { p.arity },
  'bind' => ->(p, g) { p.bind(g[:bound]) },
  'bind_call' => ->(p, g) { p.bind_call(g[:bound], 1) },
  'call' => ->(p, g) { p.call(1) },
  'comments' => ->(p, g) { p.comments },
  'curry' => ->(p, g) { p.curry },
  'lambda?' => ->(p, g) { p.lambda? },
  'new' => ->(p, g) { Proc.new { |_x| nil } },
  'source' => ->(p, g) { p.source rescue raise NoMethodError },
  'name' => ->(p, g) { p.name },
  'owner' => ->(p, g) { p.owner },
  'parameters' => ->(p, g) { p.parameters },
  'receiver' => ->(p, g) { p.receiver },
  'source_location' => ->(p, g) { p.source_location },
  'to_proc' => ->(p, g) { p.to_proc },
  'unbind' => ->(p, g) { p.unbind },
  'yield' => ->(p, g) { p.yield(1) }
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
puts "Proc/Method/UnboundMethod methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

