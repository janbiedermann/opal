# Benchmarks one call of every Array method the former benchmark/bm_array_*
# corpus measured (17 files: &, -, |, uniq and uniq! over numbers/objects/
# strings, plus the untyped flatten and join), in the fashion of
# benchmark/string-performance.rb and benchmark/hash-performance.rb:
# the same warm-up and trial machinery, ns per single call. Run with:
#
#   node exe/drill benchmark/array-performance.rb
#   METHODS=uniq,join SIZES=1,125 node exe/drill benchmark/array-performance.rb
#
# The old files used 1000-element arrays; SIZES=1000 gets that scale back.
# The binary operators get a disjoint second array, as the old a1/a2 pairs
# were (values 4000s against 5500s): `&` always answers empty, `-` removes
# nothing, `|` merges 2n distinct elements. uniq! runs on a unique array,
# as the old corpus's did, so it is its scanning no-op every call. flatten
# and join measure the old corpus's nested form: an array of one-element
# arrays. Every method answers a new array (uniq! excepted), so these are
# allocation-bound and GC-dominated: compare runs of the same case.
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002

ELEMENT_TYPES = [
  ['numbers', :number],
  ['objects', :object],
  ['strings', :string],
]

# The measured array and its operands, built per element type and size.
def build_arguments(size, kind)
  element = ->(i) { kind == :number ? i : kind == :string ? i.to_s : Object.new }
  elements = (1..size).map(&element)
  others = (size + 1..2 * size).map(&element)
  {
    array: elements,
    other: others,        # disjoint, as the old a1/a2 pairs were
    nested: elements.map { |e| [e] }, # flatten/join's old shape
  }
end

CASES = {
  '&' => ->(a, args) { a & args[:other] },
  '-' => ->(a, args) { a - args[:other] },
  '|' => ->(a, args) { a | args[:other] },
  'flatten' => ->(a, args) { args[:nested].flatten },
  'join' => ->(a, args) { args[:nested].join },
  'uniq' => ->(a, args) { a.uniq },
  'uniq!' => ->(a, args) { a.uniq! },
}

def warm(array, arguments, callable)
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
    batch.times { callable.call(array, arguments) }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    calls += batch
    current = elapsed / batch
    stable = (previous && previous > 0 && (previous - current).abs / previous < WARMUP_STABLE_RATIO) ? stable + 1 : 0
    previous = current
    break if stable >= WARMUP_STABLE_TRIALS && calls >= WARMUP_MIN_CALLS
  end
  calls
end

def measure(array, arguments, case_callable)
  warmups = warm(array, arguments, case_callable)
  best = nil
  TRIALS.times do
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    case_callable.call(array, arguments)
    estimate = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    iterations = (TRIAL_SECONDS / (estimate > 0 ? estimate : 1e-9)).ceil
    iterations = 1 if iterations < 1
    iterations = 1_000_000 if iterations > 1_000_000
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    iterations.times { case_callable.call(array, arguments) }
    elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) / iterations
    best = elapsed if best.nil? || elapsed < best
  end
  [best * 1_000_000_000, warmups]
end

sizes = ENV['SIZES'].to_s != '' ? ENV['SIZES'].split(',').map(&:to_i) : [1, 5, 25, 125]
methods = ENV['METHODS'].to_s != '' ? ENV['METHODS'].split(',') : nil

names = methods || CASES.keys.sort
results = {}
warmup_counts = []
element_types = []
ELEMENT_TYPES.each do |label, kind|
  element_types << label
  sizes.each do |size|
    arguments = build_arguments(size, kind)
    names.each do |name|
      callable = CASES[name]
      next unless callable
      value = begin
        # a fresh operand set per case: uniq! shares the measured array
        arguments = build_arguments(size, kind)
        elapsed, warmups = measure(arguments[:array], arguments, callable)
        warmup_counts << warmups
        format('%.1f', elapsed)
      rescue => error
        'n/a'
      end
      results[[name, label, size]] = value
    end
  end
end

warmup_counts.sort!
summary = warmup_counts.empty? ? '' : format('warm-up: %s calls (%s to %s per measurement)',
  warmup_counts[warmup_counts.length / 2], warmup_counts[0], warmup_counts[-1])
puts "Array methods, ns per call (#{summary}, best of #{TRIALS} trials)"
element_types.each do |label|
  puts
  puts label
  puts(['method'].concat(sizes.map { |s| s.to_s.rjust(10) }).join(' '))
  puts(['------'].concat(sizes.map { |s| '-' * 10 }).join(' '))
  names.each do |name|
    next unless CASES[name]
    row = results[[name, label, sizes[0]]] ? [name.ljust(22)] : nil
    next unless row
    sizes.each { |s| row << results[[name, label, s]].rjust(10) }
    puts row.join(' ')
  end
end
