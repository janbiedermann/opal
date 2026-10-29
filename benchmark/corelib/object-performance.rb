# Benchmarks one call of the Object/BasicObject/Kernel instance methods of
# opal/corelib (basic_object.rb, kernel.rb, object-related) plus the
# Boolean and NilClass methods (boolean.rb, nil.rb), per receiver group.
# The Kernel methods that do I/O or process control (puts, print, gets,
# system, exit, trap, sleep, at_exit...), the loader (require, load,
# eval), the frame/binding inspectors (binding, caller), control flow
# (catch/throw/loop/raise), the definition hooks (method_missing,
# singleton_method_*, initialize*) and the Opal no-op placeholders
# (private_methods...) are not benchmarked: they are I/O, unsafe to call
# in a loop, or have no runtime implementation to measure.
# Methods a receiver group lacks (BasicObject has no Kernel) answer n/a.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/object-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/object-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['object', :object],
  ['basic object', :basic],
  ['nil', :nil],
  ['true', :true],
  ['false', :false],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  {
    recv: kind == :object ? Object.new : kind == :basic ? BasicObject.new :
      kind == :nil ? nil : kind == :true ? true : false,
    name: :inspect,
    block: proc { nil },
    mod: Module.new,
    ivar: :@bench_ivar,
    re: /bench_re/,
    other: Object.new,
  }
end

CASES = {
  '!' => ->(o, g) { !o },
  '!=' => ->(o, g) { o != g[:block] },
  '==' => ->(o, g) { o == o },
  '===' => ->(o, g) { o === o },
  '__id__' => ->(o, g) { o.__id__ },
  '__send__' => ->(o, g) { o.__send__(g[:name]) },
  '!~' => ->(o, g) { o !~ g[:re] },
  '<=>' => ->(o, g) { (o.nil? || o == true || o == false) ? (raise NoMethodError) : o <=> g[:other] },
  '=~' => ->(o, g) { o =~ g[:re] },
  'Complex' => ->(o, g) { Complex(1, 2) },
  'block_given?' => ->(o, g) { block_given? },
  'catch' => ->(o, g) { catch(:bench_performance) { nil } },
  'throw' => ->(o, g) { catch(:bench_performance) { throw :bench_performance } },
  'Array' => ->(o, g) { Array(o) },
  'Float' => ->(o, g) { Float(1.5) },
  'Hash' => ->(o, g) { Hash(o) },
  'Integer' => ->(o, g) { Integer(42) },
  'Rational' => ->(o, g) { Rational(3, 4) },
  'String' => ->(o, g) { String(o) },
  'class' => ->(o, g) { o.class },
  'copy_instance_variables' => ->(o, g) { g[:other].copy_instance_variables(o) },
  'copy_singleton_methods' => ->(o, g) { g[:other].copy_singleton_methods(o) },
  'eql?' => ->(o, g) { o.eql?(o) },
  'global_variables' => ->(o, g) { global_variables },
  'clone' => ->(o, g) { o.clone },
  'define_singleton_method' => ->(o, g) { o.define_singleton_method(g[:name]) { nil } },
  'dup' => ->(o, g) { o.dup },
  'enum_for' => ->(o, g) { enum_for(g[:name]) },
  'equal?' => ->(o, g) { o.equal?(o) },
  'extend' => ->(o, g) { o.extend(g[:mod]) },
  'freeze' => ->(o, g) { o.freeze },
  'frozen?' => ->(o, g) { o.frozen? },
  'format' => ->(o, g) { format('%d-%s', 42, 'x') },
  'hash' => ->(o, g) { o.hash },
  'inspect' => ->(o, g) { o.inspect },
  'instance_eval' => ->(o, g) { o.instance_eval { self.nil? } },
  'instance_exec' => ->(o, g) { o.instance_exec(1) { |_a| nil } },
  'instance_of?' => ->(o, g) { o.instance_of?(Object) },
  'instance_variable_defined?' => ->(o, g) { o.instance_variable_defined?(g[:ivar]) },
  'instance_variable_get' => ->(o, g) { o.instance_variable_get(g[:ivar]) },
  'instance_variable_set' => ->(o, g) { (o.nil? || o == true || o == false) ? (raise NoMethodError) : o.instance_variable_set(g[:ivar], 1) },
  'instance_variables' => ->(o, g) { o.instance_variables },
  'is_a?' => ->(o, g) { o.is_a?(Object) },
  'itself' => ->(o, g) { o.itself },
  'kind_of?' => ->(o, g) { o.kind_of?(Object) },
  'lambda' => ->(o, g) { lambda { nil } },
  'method' => ->(o, g) { o.method(g[:name]) },
  'methods' => ->(o, g) { o.methods },
  'nil?' => ->(o, g) { o.nil? },
  'object_id' => ->(o, g) { o.object_id },
  'proc' => ->(o, g) { proc { nil } },
  'public_methods' => ->(o, g) { o.public_methods },
  'public_send' => ->(o, g) { o.public_send(g[:name]) },
  'rand' => ->(o, g) { rand(100) },
  'remove_instance_variable' => ->(o, g) { (o.nil? || o == true || o == false) ? (raise NoMethodError) : (o.instance_variable_set(g[:ivar], 1); o.remove_instance_variable(g[:ivar])) },
  'respond_to?' => ->(o, g) { o.respond_to?(g[:name]) },
  'send' => ->(o, g) { o.send(g[:name]) },
  'singleton_class' => ->(o, g) { o.singleton_class },
  'singleton_methods' => ->(o, g) { o.singleton_methods },
  'sprintf' => ->(o, g) { sprintf('%d-%s', 42, 'x') },
  'tap' => ->(o, g) { o.tap { |_x| nil } },
  'then' => ->(o, g) { o.then { |x| x } },
  'to_enum' => ->(o, g) { to_enum(g[:name]) },
  'to_proc' => ->(o, g) { g[:block].to_proc },
  'to_s' => ->(o, g) { o.to_s },
  'yield_self' => ->(o, g) { o.yield_self { |x| x } },
  # Boolean (true/false) and NilClass methods of corelib/boolean.rb, nil.rb
  '&' => ->(o, g) { o & true },
  '^' => ->(o, g) { o ^ true },
  '|' => ->(o, g) { o | true },
  'to_a' => ->(o, g) { o.to_a },
  'to_c' => ->(o, g) { o.to_c },
  'to_f' => ->(o, g) { o.to_f },
  'to_h' => ->(o, g) { o.to_h },
  'to_i' => ->(o, g) { o.to_i },
  'to_r' => ->(o, g) { o.to_r },
  'rationalize' => ->(o, g) { o.rationalize }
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
puts "Object/BasicObject/Kernel/Boolean/NilClass methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

