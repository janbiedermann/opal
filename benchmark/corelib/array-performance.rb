# Benchmarks one call of every Array method Opal answers (the Array and
# Enumerable lists of opal/corelib), over numbers/objects/strings, in the
# fashion of benchmark/corelib/string-performance.rb and
# benchmark/corelib/hash-performance.rb: the same warm-up and trial
# machinery, ns per single call. Run with:
#
#   node exe/drill benchmark/corelib/array-performance.rb
#   METHODS=uniq,join SIZES=1,125 node exe/drill benchmark/corelib/array-performance.rb
#
# The binary operators get a disjoint second array: `&` always answers
# empty, `-` removes nothing, `|` merges 2n distinct elements. The
# mutating methods are balanced so the measured array keeps its shape
# (push/pop, shift/unshift, insert/pop...); the ones that converge after
# their first mutation (delete_if, keep_if, reject!, filter!, compact!)
# then measure their no-op stable state, and an unchanged bang answers
# nil. to_h/assoc/rassoc/transpose run on the pairs argument, flatten!
# on a per-call copy of the nested one (flatten! answers nil once flat),
# and chunk/chunk_while/slice_*/combination/permutation/product materialize
# their Enumerator with to_a so the case measures the work and not just
# the lazy wrapper. clear is measured together with the concat that
# rebuilds the array. Methods that need comparable elements (sort, max,
# sum) answer n/a for the object group; pack only runs on numbers.
# The methods that answer a new collection are allocation-bound and
# GC-dominated: compare runs of the same case.
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002

# Array#pack lives outside opal/mini, Set#to_set autoloads corelib/set.
require 'corelib/array/pack'
require 'set'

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
  fill = elements[0]
  pairs = elements.map.with_index { |e, i| [e, i] }
  {
    array: elements,
    other: others,        # disjoint, as the old a1/a2 pairs were
    nested: elements.map { |e| [e] }, # flatten/join's old shape
    fill: fill,           # an element the measured array holds
    one: [fill],          # a one-element array (concat/product's operand)
    copy: elements.dup,   # clear's rebuild source, never mutated
    sorted: kind == :number ? elements.sort : elements,
    pairs: pairs,         # to_h/assoc/rassoc/transpose's receiver
    pair: pairs[0],
    pair_value: pairs[0][1],
    missing: kind == :number ? -1 : kind == :string ? 'missing' : Object.new,
  }
end

# Every case is `->(array, arguments)`; a few run on an argument array
# instead (to_h and friends), like flatten/join always did. The mutating
# ones restore the array's shape inside the call (push then pop and such),
# so the measured state stays stable across the warm-up and trials.
CASES = {
  '&' => ->(a, g) { a & g[:other] },
  '*' => ->(a, g) { a * ',' },
  '+' => ->(a, g) { a + g[:other] },
  '-' => ->(a, g) { a - g[:other] },
  '<<' => ->(a, g) { a << g[:fill]; a.pop },
  '[]' => ->(a, g) { a[0] },
  '[]=' => ->(a, g) { a[0] = g[:fill] },
  'all?' => ->(a, g) { a.all? { true } },
  'any?' => ->(a, g) { a.any? { false } },
  'append' => ->(a, g) { a.append(g[:fill]); a.pop },
  'assoc' => ->(a, g) { g[:pairs].assoc(g[:pair]) },
  'at' => ->(a, g) { a.at(0) },
  'bsearch' => ->(a, g) { a.bsearch { |x| (x == g[:missing] ? 0 : -1) } },
  'bsearch_index' => ->(a, g) { a.bsearch_index { |x| (x == g[:missing] ? 0 : -1) } },
  'chunk' => ->(a, g) { a.chunk { true }.to_a },
  'chunk_while' => ->(a, g) { a.chunk_while { |_x, _y| false }.to_a },
  'clear' => ->(a, g) { a.clear; a.concat(g[:copy]) },
  'collect' => ->(a, g) { a.collect { |e| e } },
  'collect!' => ->(a, g) { a.collect! { |e| e } },
  'collect_concat' => ->(a, g) { a.collect_concat { |e| [e] } },
  'combination' => ->(a, g) { a.combination(1).to_a },
  'compact' => ->(a, g) { a.compact },
  'compact!' => ->(a, g) { a.compact! },
  'concat' => ->(a, g) { a.concat(g[:one]); a.pop },
  'count' => ->(a, g) { a.count },
  'cycle' => ->(a, g) { a.cycle(1) { nil } },
  'delete' => ->(a, g) { a.delete(g[:fill]); a << g[:fill] },
  'delete_at' => ->(a, g) { a.delete_at(0); a << g[:fill] },
  'delete_if' => ->(a, g) { a.delete_if { false } },
  'detect' => ->(a, g) { a.detect { false } },
  'difference' => ->(a, g) { a.difference(g[:other]) },
  'dig' => ->(a, g) { a.dig(0) },
  'drop' => ->(a, g) { a.drop(5) },
  'drop_while' => ->(a, g) { a.drop_while { false } },
  'each' => ->(a, g) { a.each { nil } },
  'each_cons' => ->(a, g) { a.each_cons(2) { nil } },
  'each_entry' => ->(a, g) { a.each_entry { nil } },
  'each_index' => ->(a, g) { a.each_index { nil } },
  'each_slice' => ->(a, g) { a.each_slice(2) { nil } },
  'each_with_index' => ->(a, g) { a.each_with_index { |_e, _i| nil } },
  'each_with_object' => ->(a, g) { a.each_with_object([]) { |_e, o| o } },
  'empty?' => ->(a, g) { a.empty? },
  'entries' => ->(a, g) { a.entries },
  'enumerator_size' => ->(a, g) { a.enumerator_size },
  'fetch' => ->(a, g) { a.fetch(0) },
  'fill' => ->(a, g) { a.fill(g[:fill]) },
  'filter' => ->(a, g) { a.filter { true } },
  'filter!' => ->(a, g) { a.filter! { true } },
  'filter_map' => ->(a, g) { a.filter_map { |e| e } },
  'find' => ->(a, g) { a.find { false } },
  'find_all' => ->(a, g) { a.find_all { true } },
  'find_index' => ->(a, g) { a.find_index { false } },
  'first' => ->(a, g) { a.first },
  'flat_map' => ->(a, g) { a.flat_map { |e| [e] } },
  'flatten' => ->(a, g) { g[:nested].flatten },
  'flatten!' => ->(a, g) { g[:nested].dup.flatten! }, # a copy: flat answers nil
  'grep' => ->(a, g) { a.grep(NilClass) },
  'grep_v' => ->(a, g) { a.grep_v(NilClass) },
  'group_by' => ->(a, g) { a.group_by { |e| e } },
  'include?' => ->(a, g) { a.include?(g[:fill]) },
  'index' => ->(a, g) { a.index(g[:fill]) },
  'insert' => ->(a, g) { a.insert(0, g[:fill]); a.pop },
  'intersect?' => ->(a, g) { a.intersect?(g[:other]) },
  'intersection' => ->(a, g) { a.intersection(g[:other]) },
  'inject' => ->(a, g) { a.inject(0) { |m, _e| m } },
  'join' => ->(a, g) { g[:nested].join },
  'keep_if' => ->(a, g) { a.keep_if { true } },
  'last' => ->(a, g) { a.last },
  'lazy' => ->(a, g) { a.lazy },
  'length' => ->(a, g) { a.length },
  'map' => ->(a, g) { a.map { |e| e } },
  'map!' => ->(a, g) { a.map! { |e| e } },
  'max' => ->(a, g) { a.max },
  'max_by' => ->(a, g) { a.max_by { |e| e } },
  'member?' => ->(a, g) { a.member?(g[:fill]) },
  'min' => ->(a, g) { a.min },
  'min_by' => ->(a, g) { a.min_by { |e| e } },
  'minmax' => ->(a, g) { a.minmax },
  'minmax_by' => ->(a, g) { a.minmax_by { |e| e } },
  'none?' => ->(a, g) { a.none? { false } },
  'one?' => ->(a, g) { a.one? { false } },
  'pack' => ->(a, g) { a.pack('C*') },
  'partition' => ->(a, g) { a.partition { true } },
  'permutation' => ->(a, g) { a.permutation(1).to_a },
  'pop' => ->(a, g) { a.pop; a << g[:fill] },
  'prepend' => ->(a, g) { a.prepend(g[:fill]); a.pop },
  'product' => ->(a, g) { a.product(g[:one]).to_a },
  'push' => ->(a, g) { a.push(g[:fill]); a.pop },
  'rassoc' => ->(a, g) { g[:pairs].rassoc(g[:pair_value]) },
  'reduce' => ->(a, g) { a.reduce(0) { |m, _e| m } },
  'reject' => ->(a, g) { a.reject { false } },
  'reject!' => ->(a, g) { a.reject! { false } },
  'repeated_combination' => ->(a, g) { a.repeated_combination(1).to_a },
  'repeated_permutation' => ->(a, g) { a.repeated_permutation(1).to_a },
  'replace' => ->(a, g) { a.replace(g[:other]) },
  'reverse' => ->(a, g) { a.reverse },
  'reverse!' => ->(a, g) { a.reverse! },
  'reverse_each' => ->(a, g) { a.reverse_each { nil } },
  'rindex' => ->(a, g) { a.rindex(g[:fill]) },
  'rotate' => ->(a, g) { a.rotate },
  'rotate!' => ->(a, g) { a.rotate! },
  'sample' => ->(a, g) { a.sample },
  'select' => ->(a, g) { a.select { true } },
  'select!' => ->(a, g) { a.select! { true } },
  'shift' => ->(a, g) { a.shift; a << g[:fill] },
  'shuffle' => ->(a, g) { a.shuffle },
  'shuffle!' => ->(a, g) { a.shuffle! },
  'size' => ->(a, g) { a.size },
  'slice' => ->(a, g) { a.slice(0, 2) },
  'slice!' => ->(a, g) { a.slice!(0, 1); a << g[:fill] },
  'slice_after' => ->(a, g) { a.slice_after(nil).to_a },
  'slice_before' => ->(a, g) { a.slice_before(nil).to_a },
  'slice_when' => ->(a, g) { a.slice_when { |_x, _y| false }.to_a },
  'sort' => ->(a, g) { a.sort },
  'sort!' => ->(a, g) { a.sort! },
  'sort_by' => ->(a, g) { a.sort_by { |e| e.to_s } },
  'sort_by!' => ->(a, g) { a.sort_by! { |e| e.to_s } },
  'sum' => ->(a, g) { a.sum },
  'take' => ->(a, g) { a.take(5) },
  'take_while' => ->(a, g) { a.take_while { true } },
  'tally' => ->(a, g) { a.tally },
  'to_a' => ->(a, g) { a.to_a },
  'to_ary' => ->(a, g) { a.to_ary },
  'to_h' => ->(a, g) { g[:pairs].to_h },
  'to_set' => ->(a, g) { a.to_set },
  'transpose' => ->(a, g) { g[:pairs].transpose },
  'union' => ->(a, g) { a.union(g[:other]) },
  'uniq' => ->(a, g) { a.uniq },
  'uniq!' => ->(a, g) { a.uniq! },
  'unshift' => ->(a, g) { a.unshift(g[:fill]); a.pop },
  'values_at' => ->(a, g) { a.values_at(0, 1) },
  'zip' => ->(a, g) { a.zip(g[:other]) },
  '|' => ->(a, g) { a | g[:other] },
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
  puts "#{label}:"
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
