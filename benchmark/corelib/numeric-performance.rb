# Benchmarks one call of the Numeric/Integer/Float/Complex/Rational methods of
# opal/corelib/number.rb and numeric.rb, the same warm-up and trial
# machinery as benchmark/corelib/string-performance.rb, ns per single call.
# The integer bit operations (& | ^ << >> [] ~) and chr/digits/times/gcd
# only run on Integers; cases that do not apply to the group's receiver
# answer n/a (Complex has no <=>, Float has no chr...).
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/numeric-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/numeric-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['small integers', :int],
  ['big integers', :bignum],
  ['floats', :float],
  ['complex', :complex],
  ['rationals', :rational],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  receiver = kind == :int ? 42 : kind == :bignum ? (1 << 70) + 5 :
    kind == :float ? 42.5 : kind == :complex ? Complex(3, 4) : Rational(22, 7)
  {
    recv: receiver,
    other: kind == :int ? 7 : kind == :bignum ? (1 << 70) - 3 :
      kind == :float ? 1.5 : kind == :complex ? Complex(1, 2) : Rational(3, 11),
    int: 7,
    float: 1.5,
    power: 3,
  }
end

CASES = {
  '%' => ->(n, g) { n % g[:other] },
  '*' => ->(n, g) { n * g[:other] },
  '+' => ->(n, g) { n + g[:other] },
  '-' => ->(n, g) { n - g[:other] },
  '+@' => ->(n, _g) { +n },
  '-@' => ->(n, _g) { -n },
  '/' => ->(n, g) { n / g[:other] },
  '<' => ->(n, g) { n < g[:other] },
  '<=>' => ->(n, g) { n <=> g[:other] },
  '<=' => ->(n, g) { n <= g[:other] },
  '==' => ->(n, g) { n == g[:other] },
  '===' => ->(n, g) { n === g[:other] },
  '&' => ->(n, g) { n & g[:int] },
  '<<' => ->(n, g) { n << g[:int] },
  '[]' => ->(n, g) { n.kind_of?(Integer) ? n[g[:int]] : nil },
  '^' => ->(n, g) { n ^ g[:int] },
  '>>' => ->(n, g) { n >> g[:int] },
  '|' => ->(n, g) { n | g[:int] },
  '>' => ->(n, g) { n > g[:other] },
  '>=' => ->(n, g) { n >= g[:other] },
  '__coerced__' => ->(n, g) { n.coerce(g[:other]) },
  '__id__' => ->(n, _g) { n.__id__ },
  'abs' => ->(n, _g) { n.abs },
  'abs2' => ->(n, _g) { n.abs2 },
  'allbits?' => ->(n, g) { n.allbits?(g[:int]) },
  'angle' => ->(n, _g) { n.angle },
  'anybits?' => ->(n, g) { n.anybits?(g[:int]) },
  'arg' => ->(n, _g) { n.arg },
  'between?' => ->(n, g) { n.between?(1, 1000) },
  'bit_length' => ->(n, _g) { n.bit_length },
  'ceil' => ->(n, _g) { n.ceil },
  'chr' => ->(n, _g) { n.chr },
  'clamp' => ->(n, g) { n.clamp(1, g[:other].abs + 1000) },
  'coerce' => ->(n, g) { n.coerce(g[:other]) },
  'conj' => ->(n, _g) { n.conj },
  'conjugate' => ->(n, _g) { n.conjugate },
  'denominator' => ->(n, _g) { n.denominator },
  'downto' => ->(n, _g) { n.downto(n - 9) { |x| x } },
  'digits' => ->(n, _g) { n.digits },
  'div' => ->(n, g) { n.div(g[:other]) },
  'divmod' => ->(n, g) { n.divmod(g[:other]) },
  'eql?' => ->(n, _g) { n.eql?(n) },
  'equal?' => ->(n, _g) { n.equal?(n) },
  'even?' => ->(n, _g) { n.even? },
  'fdiv' => ->(n, g) { n.fdiv(g[:other]) },
  'finite?' => ->(n, _g) { n.finite? },
  'floor' => ->(n, _g) { n.floor },
  'gcd' => ->(n, g) { n.gcd(g[:other]) },
  'gcdlcm' => ->(n, g) { n.gcdlcm(g[:other]) },
  'hash' => ->(n, _g) { n.hash },
  'i' => ->(n, _g) { n.i },
  'imag' => ->(n, _g) { n.imag },
  'imaginary' => ->(n, _g) { n.imaginary },
  'infinite?' => ->(n, _g) { n.infinite? },
  'integer?' => ->(n, _g) { n.integer? },
  'is_a?' => ->(n, g) { n.is_a?(Numeric) },
  'lcm' => ->(n, g) { n.lcm(g[:other]) },
  'magnitude' => ->(n, _g) { n.magnitude },
  'modulo' => ->(n, g) { n.modulo(g[:other]) },
  'nan?' => ->(n, _g) { n.nan? },
  'negative?' => ->(n, _g) { n.negative? },
  'next' => ->(n, _g) { n.next },
  'next_float' => ->(n, _g) { n.next_float },
  'nobits?' => ->(n, g) { n.nobits?(g[:int]) },
  'nonzero?' => ->(n, _g) { n.nonzero? },
  'numerator' => ->(n, _g) { n.numerator },
  'odd?' => ->(n, _g) { n.odd? },
  'ord' => ->(n, _g) { n.ord },
  'phase' => ->(n, _g) { n.phase },
  'positive?' => ->(n, _g) { n.positive? },
  'pow' => ->(n, g) { n.pow(g[:power]) },
  'pred' => ->(n, _g) { n.pred },
  'polar' => ->(n, _g) { n.polar },
  'prev_float' => ->(n, _g) { n.prev_float },
  'quo' => ->(n, g) { n.quo(g[:other]) },
  'rationalize' => ->(n, _g) { n.rationalize },
  'real' => ->(n, _g) { n.real },
  'real?' => ->(n, _g) { n.real? },
  'rect' => ->(n, _g) { n.rect },
  'rectangular' => ->(n, _g) { n.rectangular },
  'remainder' => ->(n, g) { n.remainder(g[:other]) },
  'round' => ->(n, _g) { n.round },
  'size' => ->(n, _g) { n.size },
  'step' => ->(n, _g) { n.step(n + 9) { |x| x } },
  'succ' => ->(n, _g) { n.succ },
  'sqrt' => ->(n, g) { Integer.sqrt(n.kind_of?(Integer) && n >= 0 ? n : g[:int]) },
  'try_convert' => ->(n, _g) { Integer.try_convert(n) },
  'times' => ->(n, _g) { (n.kind_of?(Integer) && n >= 0 && n < 100) ? n.times { |x| x } : (raise ArgumentError) },
  'to_c' => ->(n, _g) { n.to_c },
  'to_f' => ->(n, _g) { n.to_f },
  'to_i' => ->(n, _g) { n.to_i },
  'to_int' => ->(n, _g) { n.to_int },
  'to_r' => ->(n, _g) { n.to_r },
  'to_s' => ->(n, _g) { n.to_s },
  'truncate' => ->(n, _g) { n.truncate },
  'upto' => ->(n, _g) { n.upto(n + 9) { |x| x } },
  'zero?' => ->(n, _g) { n.zero? },
  '~' => ->(n, _g) { ~n }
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
puts "Numeric (Integer/Float/Complex/Rational) methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

