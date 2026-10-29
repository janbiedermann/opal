# Benchmarks the Module (opal/corelib/module.rb) and Class methods: the
# visibility no-ops of corelib/unsupported.rb (public/private/protected
# and the *_defined? aliases), the refinement loader (using), the
# definition callbacks (method_added, const_added, inherited) and the
# string-eval variants (module_eval("...")) are not benchmarked.
# define_method/remove_method/undef_method/const_set/attr run repeatedly
# on the same shared module: redefining the same name is the stable
# state these calls measure; remove_class_variable re-sets first.
# The adaptive warm-up and trial machinery is the string/array/hash
# benchmark's, so every case answers ns per single call; the METHODS=
# environment narrows the cases. Run with:
#
#   node exe/drill benchmark/corelib/module-class-performance.rb
#   METHODS=sqrt,floor node exe/drill benchmark/corelib/module-class-performance.rb
WARMUP_MIN_CALLS = 5_000
WARMUP_MAX_CALLS = 1_000_000
WARMUP_BATCH_SECONDS = 0.002
WARMUP_STABLE_TRIALS = 3
WARMUP_STABLE_RATIO = 0.02
WARMUP_MAX_SECONDS = 0.5
TRIALS = 3
TRIAL_SECONDS = 0.002


GROUPS = [
  ['module', :module],
  ['class', :class],
]

# The receiver and its operands, built per group (one fresh set per case).
def build_arguments(kind)
  {
    recv: kind == :class ? Class.new : Module.new,
    other: Module.new,
    parent: Class.new,
    child: nil,
    twin: Module.new,
    twin_object: Object.new,
  }
end

CASES = {
  'alias_method' => ->(m, g) { m.alias_method(:bench_alias, :inspect) },
  '<' => ->(m, g) { g[:parent] < m },
  '<=' => ->(m, g) { g[:parent] <= m },
  '>' => ->(m, g) { m > g[:parent] },
  '>=' => ->(m, g) { m >= g[:parent] },
  'class_eval' => ->(m, g) { m.class_eval { nil } },
  'ancestors' => ->(m, g) { m.ancestors },
  'attr' => ->(m, g) { m.attr(:bench_attr) },
  'attr_accessor' => ->(m, g) { m.attr_accessor(:bench_attr_a) },
  'attr_reader' => ->(m, g) { m.attr_reader(:bench_attr_r) },
  'attr_writer' => ->(m, g) { m.attr_writer(:bench_attr_w) },
  'autoload' => ->(m, g) { m.autoload(:BenchAuto, 'set') },
  'autoload?' => ->(m, g) { m.autoload(:BenchAuto, 'set'); m.autoload?(:BenchAuto) },
  'class_exec' => ->(m, g) { m.class_exec { nil } },
  'class_variable_defined?' => ->(m, g) { m.class_variable_defined?(:@@bench_cv) },
  'class_variable_get' => ->(m, g) { m.class_variable_set(:@@bench_cv, 1); m.class_variable_get(:@@bench_cv) },
  'class_variable_set' => ->(m, g) { m.class_variable_set(:@@bench_cv, 1) },
  'class_variables' => ->(m, g) { m.class_variables },
  'const_defined?' => ->(m, g) { m.const_set(:BENCH_CONST, 1); m.const_defined?(:BENCH_CONST) },
  'const_get' => ->(m, g) { m.const_set(:BENCH_CONST, 1); m.const_get(:BENCH_CONST) },
  'const_set' => ->(m, g) { m.const_set(:BENCH_CONST, 1) },
  'constants' => ->(m, g) { m.constants },
  'copy_class_variables' => ->(m, g) { g[:twin].class_variable_set(:@@bench_cv, 1); m.copy_class_variables(g[:twin]) },
  'copy_constants' => ->(m, g) { g[:twin].const_set(:BENCH_CONST, 1); m.copy_constants(g[:twin]) },
  'extend_object' => ->(m, g) { Module.new.extend_object(g[:twin_object]) },
  'define_method' => ->(m, g) { m.define_method(:bench_m) { nil } },
  'include' => ->(m, g) { m.include(g[:other]) },
  'include?' => ->(m, g) { m.include(g[:other]); m.include?(g[:other]) },
  'included_modules' => ->(m, g) { m.included_modules },
  'instance_method' => ->(m, g) { m.instance_method(:inspect) },
  'instance_methods' => ->(m, g) { m.instance_methods },
  'method_defined?' => ->(m, g) { m.method_defined?(:inspect) },
  'public_method_defined?' => ->(m, g) { m.public_method_defined?(:inspect) },
  'module_eval' => ->(m, g) { m.module_eval { nil } },
  'module_exec' => ->(m, g) { m.module_exec { nil } },
  'module_function' => ->(m, g) { m.define_method(:bench_m) { nil }; m.module_function(:bench_m) },
  'name' => ->(m, g) { m.name },
  'prepend' => ->(m, g) { Module.new.prepend(g[:other]) },
  'remove_const' => ->(m, g) { m.const_set(:BENCH_RM, 1); m.remove_const(:BENCH_RM) },
  'remove_class_variable' => ->(m, g) { m.class_variable_set(:@@bench_cv, 1); m.remove_class_variable(:@@bench_cv) },
  'remove_method' => ->(m, g) { m.define_method(:bench_rm) { nil }; m.remove_method(:bench_rm) },
  'singleton_class?' => ->(m, g) { m.singleton_class? },
  'undef_method' => ->(m, g) { m.define_method(:bench_um) { nil }; m.undef_method(:bench_um) },
  # Class (opal/corelib/class.rb) own methods; n/a for the module group
  'allocate' => ->(m, g) { m.allocate },
  'attached_object' => ->(m, g) { g[:other].singleton_class.attached_object },
  'descendants' => ->(m, g) { m.descendants },
  'new' => ->(m, g) { m.new },
  'subclasses' => ->(m, g) { m.subclasses },
  'superclass' => ->(m, g) { m.superclass }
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
puts "Module and Class methods, ns per call (#{summary}, best of #{TRIALS} trials)"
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

