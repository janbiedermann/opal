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
# Only line coverage exists: Coverage.supported? answers false for
# :branches, :methods and :eval, and asking start for one of them raises.
module ::Coverage
  # The modes CRuby knows but this build does not measure.
  UNSUPPORTED_MODES = [:branches, :methods, :one_line, :diary, :eval].freeze

  class << self
    # Starts measuring lines. The arguments (symbols, or arrays of them)
    # and the keyword arguments name what to measure; only lines are
    # supported, and starting twice raises.
    def start(*args, **kwargs)
      raise 'coverage measurement is already setup' if running?

      modes = []
      for arg in args
        arg.is_a?(Array) ? modes.concat(arg) : modes.push(arg)
      end
      kwargs.each { |mode, on| modes.push(mode) if on }

      for mode in modes
        next if mode == :lines
        if UNSUPPORTED_MODES.include?(mode)
          raise ArgumentError, "coverage measurement for #{mode} is not supported"
        end
        raise ArgumentError, "unexpected mode #{mode.inspect}"
      end

      `Opal.coverage_start()`
      nil
    end

    # Stops measuring and answers the counts: file path -> an array with
    # one entry per line of the file, nil for a line that holds no
    # statement and the number of executions for one that does.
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

      out = {}
      `Opal.coverage.session.files`.each do |path|
        entry = `Opal.coverage.counters[#{path}]`
        counts = Array.new(`entry.total`)
        `entry.lines`.each do |line|
          counts[line - 1] = `entry.hits[#{line}]`
        end
        out[path] = counts
      end
      merge && @last_result ? merge_results(@last_result, out) : out
    end

    # True while a measurement is running.
    def running?
      `Opal.coverage.session !== null`
    end

    # Line coverage is the only mode this Opal build measures. (Unlike
    # CRuby, Opal makes no difference between a Symbol and a String, so a
    # String argument is answered too.)
    def supported?(feature)
      feature == :lines
    end

    private

    # CRuby's merge: elementwise sums of two results, nil where only one
    # side tracks the line.
    def merge_results(previous, current)
      out = {}
      for path in (previous.keys | current.keys)
        a = previous[path]
        b = current[path]
        if a.nil?
          out[path] = b
        elsif b.nil?
          out[path] = a
        else
          merged = Array.new(b.length)
          b.each_index do |i|
            x = a[i]
            y = b[i]
            merged[i] = x.nil? ? y : (y.nil? ? x : x + y)
          end
          out[path] = merged
        end
      end
      out
    end
  end
end
