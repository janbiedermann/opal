# Benchmarks Regexp and MatchData (opal/corelib/regexp.rb). Each group
# measures its own class's methods; the other class's cases answer n/a
# (NoMethodError). The subject string is fixed and matched once per
# argument build; the last_match/assignment-dependent cases (~) run on
# the last match this file performed.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/regexp-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/regexp-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['regexp', :re],
  ['match data', :md],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  re = /(\w+) (\w+)/
  subject = 'alpha bravo charlie delta'
  {
    # match, not =~: that answers the position Integer (in CRuby too),
    # only match answers the MatchData this group measures
    recv: kind == :md ? subject.match(re) : re,
    re: re,
    subject: subject,
    other: /alpha/,
  }
end

CASES = {
  '[]' => ->(x, g) { x[0] },
  '==' => ->(x, g) { x == x },
  '~' => ->(x, g) { ~x },
  'begin' => ->(x, g) { x.begin(1) },
  'captures' => ->(x, g) { x.captures },
  'casefold?' => ->(x, g) { x.casefold? },
  'compile' => ->(x, g) { Regexp.compile(g[:subject][0, 3]) },
  'end' => ->(x, g) { x.end(1) },
  'escape' => ->(x, g) { Regexp.escape(g[:subject]) },
  'fixed_encoding?' => ->(x, g) { x.fixed_encoding? },
  'last_match' => ->(x, g) { Regexp.last_match },
  'length' => ->(x, g) { x.length },
  'match' => ->(x, g) { g[:re].match(g[:subject]) },
  'match?' => ->(x, g) { g[:re].match?(g[:subject]) },
  'match_length' => ->(x, g) { x.match_length(1) },
  'named_captures' => ->(x, g) { x.named_captures },
  'names' => ->(x, g) { x.names },
  'new' => ->(x, g) { Regexp.new(g[:subject][0, 5]) },
  'offset' => ->(x, g) { x.offset(1) },
  'options' => ->(x, g) { x.options },
  'post_match' => ->(x, g) { x.post_match },
  'pre_match' => ->(x, g) { x.pre_match },
  'quote' => ->(x, g) { Regexp.quote(g[:subject]) },
  'regexp' => ->(x, g) { x.regexp },
  'size' => ->(x, g) { x.size },
  'source' => ->(x, g) { x.source },
  'string' => ->(x, g) { x.string },
  'to_a' => ->(x, g) { x.to_a },
  'to_s' => ->(x, g) { x.to_s },
  'to_set' => ->(x, g) { x.to_set },
  'union' => ->(x, g) { Regexp.union(g[:re], g[:other]) },
  'values_at' => ->(x, g) { x.values_at(1, 2) }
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
puts "Regexp and MatchData methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

