# Benchmarks one call of every Hash method Opal answers (the Hash and
# Enumerable lists of opal/corelib) plus the literal constructions, in the
# fashion of benchmark/corelib/string-performance.rb: the CASES below (over
# object/string keys) and the LITERALS. Run with:
#
#   node exe/drill benchmark/corelib/hash-performance.rb
#   METHODS=each,rehash SIZES=1,125 node exe/drill benchmark/corelib/hash-performance.rb
#
# The warm-up and trial machinery is the string benchmark's, so every
# case answers ns per single call. Cases get a fresh hash of their own
# (the destructive methods must not eat the shared one); the ones that
# converge after their first mutation (keep_if/reject!/select!/merge!)
# then measure their stable state, and delete and shift re-insert what
# they removed; clear is measured together with the replace that rebuilds
# the hash. The Enumerable methods see each entry as a [key, value] pair.
# The methods that answer a new collection (keys/to_a/to_h/reject/
# select/flatten/invert/merge/inspect/clone) are allocation-bound and
# GC-dominated: compare runs of the same case, not across cases.
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002

# Hash#to_set autoloads corelib/set.
require 'set'

KEY_TYPES = [
  ['object keys', :object],
  ['string keys', :string],
]

def build_keys(size, kind, offset = 0)
  kind == :object ? Array.new(size) { Object.new } : (1 + offset..size + offset).map(&:to_s)
end

def build_hash(keys)
  h = {}
  keys.each_with_index { |k, i| h[k] = i + 1 }
  h
end

# The arguments a method may need, from the hash being measured.
def arguments_for(size, kind)
  {
    key: nil,        # an existing key, set below
    key2: nil,       # another existing key, set below
    proc: nil,       # a default proc, set below
    value: size / 2 + 1,
    missing: nil,    # a key the hash has never seen
    twin: nil,       # a hash with equal content (==)
    other: nil,      # a hash with other keys (merge, replace)
  }
end

# One case per Hash/Enumerable method; the Enumerable ones see each entry
# as a [key, value] pair. Destructive cases converge on the fresh per-case
# hash as the header describes.
CASES = {
  '<' => ->(h, a) { h < a[:twin] },
  '<=' => ->(h, a) { h <= a[:twin] },
  '[]' => ->(h, a) { h[a[:key]] },
  '[]=' => ->(h, a) { h[a[:key]] = a[:value] },
  '==' => ->(h, a) { h == a[:twin] },
  '>' => ->(h, a) { h > a[:other] },
  '>=' => ->(h, a) { h >= a[:other] },
  'all?' => ->(h, a) { h.all? { true } },
  'any?' => ->(h, a) { h.any? { false } },
  'assoc' => ->(h, a) { h.assoc(a[:key]) },
  'chunk' => ->(h, a) { h.chunk { true }.to_a },
  'chunk_while' => ->(h, a) { h.chunk_while { |_x, _y| false }.to_a },
  'clear' => ->(h, a) { h.clear },
  'clone' => ->(h, a) { h.clone },
  'collect' => ->(h, a) { h.collect { |pair| pair } },
  'collect_concat' => ->(h, a) { h.collect_concat { |pair| [pair] } },
  'compact' => ->(h, a) { h.compact },
  'compact!' => ->(h, a) { h.compact! },
  'compare_by_identity' => ->(h, a) { h.compare_by_identity },
  'compare_by_identity?' => ->(h, a) { h.compare_by_identity? },
  'count' => ->(h, a) { h.count },
  'cycle' => ->(h, a) { h.cycle(1) { nil } },
  'default' => ->(h, a) { h.default },
  'default=' => ->(h, a) { h.default = a[:value] },
  'default_proc' => ->(h, a) { h.default_proc },
  'default_proc=' => ->(h, a) { h.default_proc = a[:proc] },
  'delete' => ->(h, a) { h.delete(a[:key]); h[a[:key]] = a[:value] },
  'delete_if' => ->(h, a) { h.delete_if { false } },
  'detect' => ->(h, a) { h.detect { false } },
  'dig' => ->(h, a) { h.dig(a[:key]) },
  'drop' => ->(h, a) { h.drop(5) },
  'drop_while' => ->(h, a) { h.drop_while { false } },
  'each' => ->(h, a) { h.each { |_k, _v| nil } },
  'each_cons' => ->(h, a) { h.each_cons(2) { nil } },
  'each_entry' => ->(h, a) { h.each_entry { nil } },
  'each_key' => ->(h, a) { h.each_key { |_k| nil } },
  'each_pair' => ->(h, a) { h.each_pair { |_k, _v| nil } },
  'each_slice' => ->(h, a) { h.each_slice(2) { nil } },
  'each_value' => ->(h, a) { h.each_value { |_v| nil } },
  'each_with_index' => ->(h, a) { h.each_with_index { |_pair, _i| nil } },
  'each_with_object' => ->(h, a) { h.each_with_object({}) { |pair, memo| memo } },
  'empty?' => ->(h, a) { h.empty? },
  'entries' => ->(h, a) { h.entries },
  'enumerator_size' => ->(h, a) { h.enumerator_size },
  'except' => ->(h, a) { h.except(a[:missing]) },
  'except!' => ->(h, a) { h.except!(a[:missing]) },
  'fetch' => ->(h, a) { h.fetch(a[:key]) },
  'fetch_values' => ->(h, a) { h.fetch_values(a[:key], a[:key2]) },
  'filter' => ->(h, a) { h.filter { true } },
  'filter!' => ->(h, a) { h.filter! { true } },
  'filter_map' => ->(h, a) { h.filter_map { |pair| pair } },
  'find' => ->(h, a) { h.find { false } },
  'find_all' => ->(h, a) { h.find_all { true } },
  'find_index' => ->(h, a) { h.find_index { false } },
  'first' => ->(h, a) { h.first },
  'flat_map' => ->(h, a) { h.flat_map { |pair| [pair] } },
  'flatten' => ->(h, a) { h.flatten },
  'grep' => ->(h, a) { h.grep(NilClass) },
  'grep_v' => ->(h, a) { h.grep_v(NilClass) },
  'group_by' => ->(h, a) { h.group_by { |pair| pair[1] } },
  'has_key?' => ->(h, a) { h.has_key?(a[:key]) },
  'has_value?' => ->(h, a) { h.has_value?(a[:value]) },
  'hash' => ->(h, a) { h.hash },
  'include?' => ->(h, a) { h.include?(a[:key]) },
  'index' => ->(h, a) { h.index(a[:value]) },
  'indexes' => ->(h, a) { h.indexes(a[:key], a[:key2]) },
  'indices' => ->(h, a) { h.indices(a[:key], a[:key2]) },
  'inject' => ->(h, a) { h.inject(0) { |m, _pair| m } },
  'inspect' => ->(h, a) { h.inspect },
  'invert' => ->(h, a) { h.invert },
  'keep_if' => ->(h, a) { h.keep_if { |_k, v| v % 2 == 0 } },
  'key' => ->(h, a) { h.key(a[:value]) },
  'key?' => ->(h, a) { h.key?(a[:key]) },
  'keys' => ->(h, a) { h.keys },
  'lazy' => ->(h, a) { h.lazy },
  'length' => ->(h, a) { h.length },
  'map' => ->(h, a) { h.map { |pair| pair } },
  'max' => ->(h, a) { h.max },
  'max_by' => ->(h, a) { h.max_by { |pair| pair[1] } },
  'member?' => ->(h, a) { h.member?(a[:key]) },
  'merge' => ->(h, a) { h.merge(a[:other]) },
  'merge!' => ->(h, a) { h.merge!(a[:other]) },
  'min' => ->(h, a) { h.min },
  'min_by' => ->(h, a) { h.min_by { |pair| pair[1] } },
  'minmax' => ->(h, a) { h.minmax },
  'minmax_by' => ->(h, a) { h.minmax_by { |pair| pair[1] } },
  'none?' => ->(h, a) { h.none? { false } },
  'one?' => ->(h, a) { h.one? { false } },
  'partition' => ->(h, a) { h.partition { true } },
  'rassoc' => ->(h, a) { h.rassoc(a[:value]) },
  'reduce' => ->(h, a) { h.reduce(0) { |m, _pair| m } },
  'rehash' => ->(h, a) { h.rehash },
  'reject' => ->(h, a) { h.reject { |_k, v| v % 2 == 0 } },
  'reject!' => ->(h, a) { h.reject! { |_k, v| v % 2 == 0 } },
  'replace' => ->(h, a) { h.replace(a[:other]) },
  'reverse_each' => ->(h, a) { h.reverse_each { nil } },
  'select' => ->(h, a) { h.select { |_k, v| v % 2 == 0 } },
  'select!' => ->(h, a) { h.select! { |_k, v| v % 2 == 0 } },
  'size' => ->(h, a) { h.size },
  # shift the front entry and put it back
  'shift' => ->(h, a) { k, v = h.shift; h[k] = v },
  'slice' => ->(h, a) { h.slice(a[:key], a[:key2]) },
  'slice_after' => ->(h, a) { h.slice_after(nil).to_a },
  'slice_before' => ->(h, a) { h.slice_before(nil).to_a },
  'slice_when' => ->(h, a) { h.slice_when { |_x, _y| false }.to_a },
  'sort' => ->(h, a) { h.sort },
  'sort_by' => ->(h, a) { h.sort_by { |pair| pair[1] } },
  'store' => ->(h, a) { h.store(a[:key], a[:value]) },
  'sum' => ->(h, a) { h.sum { |pair| pair[1] } },
  'take' => ->(h, a) { h.take(5) },
  'take_while' => ->(h, a) { h.take_while { true } },
  'tally' => ->(h, a) { h.tally },
  'to_a' => ->(h, a) { h.to_a },
  'to_h' => ->(h, a) { h.to_h },
  'to_hash' => ->(h, a) { h.to_hash },
  'to_set' => ->(h, a) { h.to_set },
  'transform_keys' => ->(h, a) { h.transform_keys { |k| k } },
  'transform_keys!' => ->(h, a) { h.transform_keys! { |k| k } },
  'transform_values' => ->(h, a) { h.transform_values { |v| v } },
  'transform_values!' => ->(h, a) { h.transform_values! { |v| v } },
  'uniq' => ->(h, a) { h.uniq },
  'update' => ->(h, a) { h.update(a[:other]) },
  'value?' => ->(h, a) { h.value?(a[:value]) },
  'values' => ->(h, a) { h.values },
  'values_at' => ->(h, a) { h.values_at(a[:key], a[:key2]) },
  'zip' => ->(h, a) { h.zip },
}

# The literal constructors (the only cases that ignore the measured hash
# and the SIZES grid). The small ones are 8-pair literals; the large ones
# use 125 pairs, since a 1000-pair literal is a 50 KB line.
LITERALS = {
  'literal object small' => lambda { {Object.new => 'b', Object.new => 'd', Object.new => 'f', Object.new => 'h', Object.new => 'j', Object.new => 'l', Object.new => 'n', Object.new => 'p'} },
  'literal object large' => lambda { {Object.new => '0', Object.new => '1', Object.new => '2', Object.new => '3', Object.new => '4', Object.new => '5', Object.new => '6', Object.new => '7', Object.new => '8', Object.new => '9', Object.new => '10', Object.new => '11', Object.new => '12', Object.new => '13', Object.new => '14', Object.new => '15', Object.new => '16', Object.new => '17', Object.new => '18', Object.new => '19', Object.new => '20', Object.new => '21', Object.new => '22', Object.new => '23', Object.new => '24', Object.new => '25', Object.new => '26', Object.new => '27', Object.new => '28', Object.new => '29', Object.new => '30', Object.new => '31', Object.new => '32', Object.new => '33', Object.new => '34', Object.new => '35', Object.new => '36', Object.new => '37', Object.new => '38', Object.new => '39', Object.new => '40', Object.new => '41', Object.new => '42', Object.new => '43', Object.new => '44', Object.new => '45', Object.new => '46', Object.new => '47', Object.new => '48', Object.new => '49', Object.new => '50', Object.new => '51', Object.new => '52', Object.new => '53', Object.new => '54', Object.new => '55', Object.new => '56', Object.new => '57', Object.new => '58', Object.new => '59', Object.new => '60', Object.new => '61', Object.new => '62', Object.new => '63', Object.new => '64', Object.new => '65', Object.new => '66', Object.new => '67', Object.new => '68', Object.new => '69', Object.new => '70', Object.new => '71', Object.new => '72', Object.new => '73', Object.new => '74', Object.new => '75', Object.new => '76', Object.new => '77', Object.new => '78', Object.new => '79', Object.new => '80', Object.new => '81', Object.new => '82', Object.new => '83', Object.new => '84', Object.new => '85', Object.new => '86', Object.new => '87', Object.new => '88', Object.new => '89', Object.new => '90', Object.new => '91', Object.new => '92', Object.new => '93', Object.new => '94', Object.new => '95', Object.new => '96', Object.new => '97', Object.new => '98', Object.new => '99', Object.new => '100', Object.new => '101', Object.new => '102', Object.new => '103', Object.new => '104', Object.new => '105', Object.new => '106', Object.new => '107', Object.new => '108', Object.new => '109', Object.new => '110', Object.new => '111', Object.new => '112', Object.new => '113', Object.new => '114', Object.new => '115', Object.new => '116', Object.new => '117', Object.new => '118', Object.new => '119', Object.new => '120', Object.new => '121', Object.new => '122', Object.new => '123', Object.new => '124'} },
  'literal string small' => lambda { {'a' => 'b', 'c' => 'd', 'e' => 'f', 'g' => 'h', 'i' => 'j', 'k' => 'l', 'm' => 'n', 'o' => 'p'} },
  'literal string large' => lambda { {'0_key' => '0', '1_key' => '1', '2_key' => '2', '3_key' => '3', '4_key' => '4', '5_key' => '5', '6_key' => '6', '7_key' => '7', '8_key' => '8', '9_key' => '9', '10_key' => '10', '11_key' => '11', '12_key' => '12', '13_key' => '13', '14_key' => '14', '15_key' => '15', '16_key' => '16', '17_key' => '17', '18_key' => '18', '19_key' => '19', '20_key' => '20', '21_key' => '21', '22_key' => '22', '23_key' => '23', '24_key' => '24', '25_key' => '25', '26_key' => '26', '27_key' => '27', '28_key' => '28', '29_key' => '29', '30_key' => '30', '31_key' => '31', '32_key' => '32', '33_key' => '33', '34_key' => '34', '35_key' => '35', '36_key' => '36', '37_key' => '37', '38_key' => '38', '39_key' => '39', '40_key' => '40', '41_key' => '41', '42_key' => '42', '43_key' => '43', '44_key' => '44', '45_key' => '45', '46_key' => '46', '47_key' => '47', '48_key' => '48', '49_key' => '49', '50_key' => '50', '51_key' => '51', '52_key' => '52', '53_key' => '53', '54_key' => '54', '55_key' => '55', '56_key' => '56', '57_key' => '57', '58_key' => '58', '59_key' => '59', '60_key' => '60', '61_key' => '61', '62_key' => '62', '63_key' => '63', '64_key' => '64', '65_key' => '65', '66_key' => '66', '67_key' => '67', '68_key' => '68', '69_key' => '69', '70_key' => '70', '71_key' => '71', '72_key' => '72', '73_key' => '73', '74_key' => '74', '75_key' => '75', '76_key' => '76', '77_key' => '77', '78_key' => '78', '79_key' => '79', '80_key' => '80', '81_key' => '81', '82_key' => '82', '83_key' => '83', '84_key' => '84', '85_key' => '85', '86_key' => '86', '87_key' => '87', '88_key' => '88', '89_key' => '89', '90_key' => '90', '91_key' => '91', '92_key' => '92', '93_key' => '93', '94_key' => '94', '95_key' => '95', '96_key' => '96', '97_key' => '97', '98_key' => '98', '99_key' => '99', '100_key' => '100', '101_key' => '101', '102_key' => '102', '103_key' => '103', '104_key' => '104', '105_key' => '105', '106_key' => '106', '107_key' => '107', '108_key' => '108', '109_key' => '109', '110_key' => '110', '111_key' => '111', '112_key' => '112', '113_key' => '113', '114_key' => '114', '115_key' => '115', '116_key' => '116', '117_key' => '117', '118_key' => '118', '119_key' => '119', '120_key' => '120', '121_key' => '121', '122_key' => '122', '123_key' => '123', '124_key' => '124'} },
  'literal mixed small' => lambda { {'a' => 'b', Object.new => 'd', 'e' => 'f', Object.new => 'h', 'i' => 'j', Object.new => 'l', 'm' => 'n', Object.new => 'p'} },
  'literal mixed large' => lambda { {'0_key' => '0', Object.new => '1', '2_key' => '2', Object.new => '3', '4_key' => '4', Object.new => '5', '6_key' => '6', Object.new => '7', '8_key' => '8', Object.new => '9', '10_key' => '10', Object.new => '11', '12_key' => '12', Object.new => '13', '14_key' => '14', Object.new => '15', '16_key' => '16', Object.new => '17', '18_key' => '18', Object.new => '19', '20_key' => '20', Object.new => '21', '22_key' => '22', Object.new => '23', '24_key' => '24', Object.new => '25', '26_key' => '26', Object.new => '27', '28_key' => '28', Object.new => '29', '30_key' => '30', Object.new => '31', '32_key' => '32', Object.new => '33', '34_key' => '34', Object.new => '35', '36_key' => '36', Object.new => '37', '38_key' => '38', Object.new => '39', '40_key' => '40', Object.new => '41', '42_key' => '42', Object.new => '43', '44_key' => '44', Object.new => '45', '46_key' => '46', Object.new => '47', '48_key' => '48', Object.new => '49', '50_key' => '50', Object.new => '51', '52_key' => '52', Object.new => '53', '54_key' => '54', Object.new => '55', '56_key' => '56', Object.new => '57', '58_key' => '58', Object.new => '59', '60_key' => '60', Object.new => '61', '62_key' => '62', Object.new => '63', '64_key' => '64', Object.new => '65', '66_key' => '66', Object.new => '67', '68_key' => '68', Object.new => '69', '70_key' => '70', Object.new => '71', '72_key' => '72', Object.new => '73', '74_key' => '74', Object.new => '75', '76_key' => '76', Object.new => '77', '78_key' => '78', Object.new => '79', '80_key' => '80', Object.new => '81', '82_key' => '82', Object.new => '83', '84_key' => '84', Object.new => '85', '86_key' => '86', Object.new => '87', '88_key' => '88', Object.new => '89', '90_key' => '90', Object.new => '91', '92_key' => '92', Object.new => '93', '94_key' => '94', Object.new => '95', '96_key' => '96', Object.new => '97', '98_key' => '98', Object.new => '99', '100_key' => '100', Object.new => '101', '102_key' => '102', Object.new => '103', '104_key' => '104', Object.new => '105', '106_key' => '106', Object.new => '107', '108_key' => '108', Object.new => '109', '110_key' => '110', Object.new => '111', '112_key' => '112', Object.new => '113', '114_key' => '114', Object.new => '115', '116_key' => '116', Object.new => '117', '118_key' => '118', Object.new => '119', '120_key' => '120', Object.new => '121', '122_key' => '122', Object.new => '123', '124_key' => '124'} },
}

def warm(hash, arguments, callable)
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
    batch.times { callable.call(hash, arguments) }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    calls += batch
    current = elapsed / batch
    stable = (previous && previous > 0 && (previous - current).abs / previous < WARMUP_STABLE_RATIO) ? stable + 1 : 0
    previous = current
    break if stable >= WARMUP_STABLE_TRIALS && calls >= WARMUP_MIN_CALLS
  end
  calls
end

def measure(hash, arguments, case_callable)
  warmups = warm(hash, arguments, case_callable)
  best = nil
  TRIALS.times do
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    case_callable.call(hash, arguments)
    estimate = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    iterations = (TRIAL_SECONDS / (estimate > 0 ? estimate : 1e-9)).ceil
    iterations = 1 if iterations < 1
    iterations = 1_000_000 if iterations > 1_000_000
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    iterations.times { case_callable.call(hash, arguments) }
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
key_types = []
KEY_TYPES.each do |label, kind|
  key_types << label
  sizes.each do |size|
    keys = build_keys(size, kind)
    arguments = arguments_for(size, kind)
    arguments[:key] = keys[size / 2]
    arguments[:key2] = keys[0]
    arguments[:proc] = proc { |_h, k| k }
    arguments[:missing] = kind == :object ? Object.new : "#{size}_missing"
    arguments[:twin] = build_hash(kind == :object ? keys : build_keys(size, kind))
    arguments[:other] = build_hash(build_keys(size, kind, size))
    names.each do |name|
      callable = CASES[name]
      next unless callable
      value = begin
        # a fresh hash per case: the destructive ones eat the shared state
        elapsed, warmups = measure(build_hash(keys), arguments, callable)
        warmup_counts << warmups
        format('%.1f', elapsed)
      rescue => error
        'n/a'
      end
      results[[name, label, size]] = value
    end
  end
end

literal_results = {}
literal_names = methods ? LITERALS.keys.select { |name| methods.include?(name) } : LITERALS.keys
literal_names.each do |name|
  callable = LITERALS[name]
  value = begin
    elapsed, warmups = measure(nil, nil, callable)
    warmup_counts << warmups
    format('%.1f', elapsed)
  rescue => error
    'n/a'
  end
  literal_results[name] = value
end

warmup_counts.sort!
summary = warmup_counts.empty? ? '' : format('warm-up: %s calls (%s to %s per measurement)',
  warmup_counts[warmup_counts.length / 2], warmup_counts[0], warmup_counts[-1])
puts "Hash methods, ns per call (#{summary}, best of #{TRIALS} trials)"
key_types.each do |label|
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

if !literal_names.empty?
  puts
  puts 'literal construction (one hash literal, ns per call)'
  literal_names.each { |name| puts [name.ljust(22), literal_results[name].rjust(10)].join(' ') }
end
