# backtick_javascript: true
# The Coverage module: which lines of the files that run while coverage is
# started get executed, and how often. It is the Ruby front-end of the
# compiler's `coverage` option - lib/opal/compiler/transforms/coverage.mjs
# counts the lines, opal/runtime/coverage.js keeps the registry this module
# reads.
#
# Counting is decided at compile time: Coverage.start switches it on for
# everything the platform loaders compile from there on
# (Opal.coverage.compile_enabled), so a file required *before* the start is
# not tracked (as in CRuby, the file that starts coverage is not tracked
# either; files loaded before the start and executed later are not tracked
# here, where CRuby would track them).
#
# Only line coverage and its eval: true switch exist: Coverage.supported?
# answers false for :branches, :methods, :one_line and :diary, and asking
# start for one of those raises.
module ::Coverage
  # The modes CRuby knows but this build does not measure.
  UNSUPPORTED_MODES = [:branches, :methods, :one_line, :diary].freeze

  class << self
    # Starts measuring lines. The arguments (symbols, or arrays of them)
    # and the keyword arguments name what to measure; lines and the eval:
    # switch are supported, and starting twice raises. As in CRuby, the
    # keyword form switches the result over: its values are {lines: [...]}
    # hashes where the bare form answers the arrays.
    def start(*args, **kwargs)
      raise 'coverage measurement is already setup' if running?

      modes = []
      for arg in args
        arg.is_a?(Array) ? modes.concat(arg) : modes.push(arg)
      end
      kwargs.each { |mode, on| modes.push(mode) if on }

      for mode in modes
        next if mode == :lines || mode == :eval
        if UNSUPPORTED_MODES.include?(mode)
          raise ArgumentError, "coverage measurement for #{mode} is not supported"
        end
        raise ArgumentError, "unexpected mode #{mode.inspect}"
      end

      `Opal.coverage_start(#{kwargs[:eval] ? true : false}, #{!kwargs.empty?})`
      nil
    end

    # Stops measuring and answers the counts: file path -> an array with
    # one entry per line of the file, nil for a line that holds no
    # statement and the number of executions for one that does (that array
    # wrapped in a {lines: ...} Hash in the keyword start form).
    # merge: true adds the counts to the previous result instead.
    def result(merge: nil)
      out = peek_result(merge: merge)
      `Opal.coverage_stop()`
      @last_result = out
      out
    end

    # The same counts without stopping the measurement.
    def peek_result(merge: nil)
      raise 'coverage measurement is not enabled' unless running?

      hash_form = `Opal.coverage.hash_form`
      out = {}
      `Opal.coverage.session.files`.each do |path|
        entry = `Opal.coverage.counters[#{path}]`
        counts = Array.new(`entry.total`)
        `entry.lines`.each do |line|
          counts[line - 1] = `entry.hits[#{line}]`
        end
        out[path] = hash_form ? { lines: counts } : counts
      end
      merge && @last_result ? merge_results(@last_result, out) : out
    end

    # True while a measurement is running.
    def running?
      `Opal.coverage.session !== null`
    end

    # The eval bridges' seam (Kernel#eval, Module#module_eval,
    # BasicObject#instance_eval - the paths behind the compiler's eval
    # special forms), called while a session started with the eval: mode
    # runs. All the semantics live in opal/runtime/coverage.js's
    # coverage_eval_opts; this only names the call site for a file-less
    # eval, which the special forms know at compile time but these runtime
    # paths must read from the caller. Answers the (possibly padded)
    # string; options is updated in place. backtrace counts the caller's
    # frame: 2 behind the bridge methods, 1 for a direct call.
    def eval_coverage(string, file, lineno, options, backtrace = 2)
      return string unless `Opal.coverage_eval_on()`

      key = "(eval)"
      key_line = 0
      if file.nil?
        frame = caller(backtrace, 1)&.first
        m = frame&.match(/\A(.*?):(\d+)(?::\d+)?:/)
        key = m[1] if m
        key_line = m[2].to_i if m
      end
      `Opal.coverage_apply_eval_opts(#{options}, #{string}, #{file}, #{lineno}, #{key}, #{key_line})`
    end

    # Line coverage and the eval: switch are what this Opal build measures.
    # (Unlike CRuby, Opal makes no difference between a Symbol and a String,
    # so a String argument is answered too.)
    def supported?(feature)
      feature == :lines || feature == :eval
    end

    private

    # CRuby's merge: elementwise sums of two results, nil where only one
    # side tracks the line. Values are arrays, or {lines: [...]} hashes in
    # the keyword start form.
    def merge_results(previous, current)
      out = {}
      for path in (previous.keys | current.keys)
        a = previous[path]
        b = current[path]
        if a.nil?
          out[path] = b
        elsif b.nil?
          out[path] = a
        elsif Hash === a
          out[path] = { lines: merge_lines(a[:lines], b[:lines]) }
        else
          out[path] = merge_lines(a, b)
        end
      end
      out
    end

    def merge_lines(a, b)
      merged = Array.new(b.length)
      b.each_index do |i|
        x = a[i]
        y = b[i]
        merged[i] = x.nil? ? y : (y.nil? ? x : x + y)
      end
      merged
    end
  end
end
