# helpers: truthy, eqeq, eqeqeq, rb_gt, rb_lt, is_a, thrower, find_super, send2, coerce_to_or_raise, respond_to, raise, yield1
# backtick_javascript: true
# use_strict: true

require 'corelib/enumerable'

class ::Range
  include ::Enumerable

  `self.$$prototype.$$is_range = true`

  attr_reader :begin, :end

  def initialize(first, last, exclude = false)
    # CRuby range_initialize runs range_modify first: a frozen Range - and
    # every Range becomes frozen at initialize unless the class is a subclass
    # - refuses a second initialize with FrozenError
    if `self.$$frozen`
      ::Kernel.raise ::FrozenError, "can't modify frozen #{self.class}: #{self}"
    end

    # CRuby range_init: an incomparable pair raises, but a pair of Integers
    # or a nil side never sends #<=> (a mock bound never sees a nil argument)
    unless (`(first.$$is_number && last.$$is_number &&
              Number.isSafeInteger(first) && Number.isSafeInteger(last))` ||
            first.nil? || last.nil?)
      ::Kernel.raise ::ArgumentError, 'bad value for range' unless first <=> last
    end

    @begin = first
    @end   = last
    @excl  = exclude

    freeze if `self.$$class === #{::Range}` # range_init's CLASS_OF(range) == rb_cRange
  end

  def ===(value)
    `value.$$is_range ? false : self['$cover?'](value)`
  end

  %x{
    function is_infinite(self) {
      if (self.begin === nil || self.end === nil ||
          self.begin === -Infinity || self.end === Infinity ||
          self.begin === Infinity || self.end === -Infinity) return true;
      return false;
    }

    // CRuby's Numeric cover for the range.c range_max walk branch: Floats
    // and Integers are the JS numbers, Rational/Complex are Numeric objects
    function is_numeric_bound(v) {
      return v.$$is_number || $is_a(v, #{::Numeric});
    }

    // a value's class name spelled like CRuby's error messages do
    function $range_value_name(v) {
      if (v === nil) return 'NilClass';
      if (v.$$is_number) return Number.isInteger(v) ? 'Integer' : 'Float';
      if (v.$$is_string) return 'String';
      var cls = v.$$class;
      return cls && cls.$name ? String(cls.$name()) : 'Object';
    }

    // `a <=> b || 1`: an incomparable pair counts as "a after b"
    function range_compare(a, b) {
      let cmp = a['$<=>'](b);
      return cmp === nil ? 1 : cmp;
    }

    // Range#first(n)/#last(n): CRuby's rb_check_arity over to_int, which
    // also rejects a to_int that answers a non-Integer
    function range_count_arg(n) {
      var v = $coerce_to_or_raise(n, Opal.Integer, 'to_int');
      if (!v.$$is_number) {
        var name = $range_value_name(n);
        $raise(Opal.TypeError, "can't convert " + name + ' to Integer (' +
          name + '#to_int gives ' + $range_value_name(v) + ')');
      }
      return v;
    }

    // numeric.c ruby_float_step_size: the walk count, with the epsilon
    // slack that folds fp-drifted last steps back into range
    function float_step_size(beg, fin, unit, excl) {
      var eps = Number.EPSILON, n, err, d;

      if (unit === 0) return Infinity;
      if (!isFinite(unit)) return unit > 0 ? (beg <= fin ? 1 : 0) : (beg >= fin ? 1 : 0);

      n = (fin - beg) / unit;
      err = (Math.abs(beg) + Math.abs(fin) + Math.abs(fin - beg)) / Math.abs(unit) * eps;
      if (err > 0.5) err = 0.5;

      if (excl) {
        if (n <= 0) return 0;
        if (n < 1) n = 0;
        else n = Math.floor(n - err);
        d = (n + 1) * unit + beg;
        if (beg < fin) {
          if (d < fin) n++;
        }
        else if (beg > fin) {
          if (d > fin) n++;
        }
      }
      else {
        if (n < 0) return 0;
        n = Math.floor(n + err);
        d = (n + 1) * unit + beg;
        if (beg < fin) {
          if (d <= fin) n++;
        }
        else if (beg > fin) {
          if (d >= fin) n++;
        }
      }
      return n + 1;
    }
  }

  # CRuby 4.1 Range#clamp: both endpoints move into the bounds; the two
  # argument form is exactly the inclusive Range form (a nil bound is an
  # infinity). When the clamped endpoints collapse, the answer is the
  # inclusive (v..v) if both sides moved to one equal bound pair ((1..10)
  # .clamp(3, 3) is (3..3)), and the empty (x...x) otherwise - naming the
  # MIN bound when self sits below it ((1..10).clamp(20, 30) is (20...20)),
  # when the bounds pinch self from both sides ((1..2).clamp(3, 3)), or
  # when an end sits strictly under the min bound ((1..10).clamp(-10, 0)
  # is (0...0)); self entirely above names the MAX bound ((20..30).clamp
  # (1..10) is (10...10)), probed pair for pair on preview1. The end's
  # exclusion flag is the ARGUMENT Range's when the answer's end value
  # came from that end (an endless self included); when self's end is
  # kept, self's flag holds - unless the argument's end coincides with it,
  # where either Range's exclusion makes the answer exclusive ((1..10)
  # .clamp(3...10) is (3...10) but (1..5).clamp(3...7) stays (3..5)).
  # nil bounds and nil endpoints are the infinities: they never clamp and
  # never compare. The answer is always a plain Range, never a subclass.
  def clamp(min, max = undefined)
    arg_excl = false
    if `max === undefined`
      unless min.respond_to?(:begin) && min.respond_to?(:end) && min.respond_to?(:exclude_end?)
        ::Kernel.raise ::TypeError, "wrong argument type #{min.class} (expected Range)"
      end
      arg_excl = min.exclude_end?
      # (min, max = min.begin, min.end) would re-read the just-written min;
      # CRuby assigns pair by pair, so the second begin comes from the new min.
      b, e = min.begin, min.end
      min, max = b, e
    end

    unless min.nil? || max.nil?
      cmp = min <=> max
      if cmp.nil? || cmp > 0
        raise ::ArgumentError, 'min argument must be less than or equal to max argument'
      end
    end

    if min.nil?
      nb = @begin
    elsif self.begin.nil?
      # beginless: -infinity is always below min, so min wins
      nb = min
    else
      c = self.begin <=> min
      if c.nil?
        raise ::ArgumentError, "comparison of #{self.begin.class} with #{min.inspect} failed: comparator returned nil"
      elsif c < 0
        nb = min
      else
        nb = @begin
      end
    end

    if max.nil?
      ne = @end
      end_from_arg = false
    elsif self.end.nil?
      # endless: +infinity is always above max, the value comes from the
      # bound; probed (0...).clamp(0, 10) is (0..10)
      ne = max
      end_from_arg = true
    else
      c = self.end <=> max
      if c.nil?
        raise ::ArgumentError, "comparison of #{self.end.class} with #{max.inspect} failed: comparator returned nil"
      elsif c > 0
        ne = max
        end_from_arg = true
      else
        ne = @end
        end_from_arg = false
      end
    end

    if nb == min && max != nil && ne == max && nb == ne
      # both sides moved to one equal bound pair: the inclusive point
      return ::Range.new(nb, ne, false)
    end

    # The empty (x...x) test is the spaceship compared, not its truthiness
    # - Opal nil is JS-truthy and -1 is too. The gap opens at the bound the
    # clamped begin came from, except when the end value sits at the max
    # bound (self entirely above: (20..30).clamp(1..10) is (10...10)).
    unless nb == ne
      c = nb <=> ne
      if c && c > 0
        return (max != nil && ne == max) ? ::Range.new(max, max, true) : ::Range.new(min, min, true)
      end
    end

    excl = end_from_arg ? arg_excl : (exclude_end? || (arg_excl && max != nil && ne == max))
    ::Range.new(nb, ne, excl)
  end

  def count(&block)
    if !block_given? && `is_infinite(self)`
      return ::Float::INFINITY
    end
    super
  end

  def to_a
    # CRuby range_to_a raises RangeError for an endless range; a beginless
    # one falls through to the walk's TypeError ("can't iterate from
    # NilClass")
    ::Kernel.raise ::RangeError, 'cannot convert endless range to an array' if @end.nil?
    super
  end

  def cover?(value)
    %x{
      let $begin = self.begin,
          $end = self.end,
          excl = self.excl;

      if (value.$$is_range) {
        let val_begin = value.$begin(),
            val_end = value.$end(),
            val_excl = value['$exclude_end?']();

        if (($begin !== nil && val_begin === nil) ||
            ($end !== nil && val_end === nil) ||
            (val_begin !== nil && val_end !== nil &&
              ($truthy(val_excl) ? range_compare(val_begin, val_end) >= 0 : range_compare(val_begin, val_end) > 0)) ||
            (val_begin !== nil && !self['$cover?'](val_begin))) {
          return false;
        }

        let cmp = range_compare($end, val_end);

        if ($eqeq(excl, val_excl)) return cmp >= 0;
        if ($truthy(excl)) return cmp > 0;
        if (cmp >= 0) return true;

        // self.end sits below val_end and val excludes its end: only a
        // walkable val range has a known rightmost value to compare here
        if (!(val_begin.$$is_number && val_end.$$is_number) &&
            !(val_begin !== nil && (val_begin.$$is_string || $is_a(val_begin, #{::Numeric}) ||
                                    $respond_to(val_begin, '$succ')))) {
          return false;
        }

        let right;
        if (val_begin.$$is_number && val_end.$$is_number) {
          right = val_end % 1 === 0 ? val_end - 1 : val_end;
        } else {
          let last = nil;
          value['$each'].$$p = function (v) { last = v; };
          value['$each']();
          right = last;
        }

        return $truthy(excl) ? range_compare(right, $end) < 0 : range_compare(right, $end) <= 0;
      }

      if ($begin !== nil && range_compare($begin, value) > 0) return false;
      if ($end === nil) return true;

      let end_cmp = range_compare(value, $end);
      return $truthy(excl) ? end_cmp < 0 : end_cmp <= 0;
    }
  end

  def each(&block)
    return enum_for(:each) { size } unless block_given?

    %x{
      var i, limit;

      if (#{@begin}.$$is_number && #{@end}.$$is_number) {
        if (#{@begin} % 1 !== 0) {
          #{::Kernel.raise ::TypeError, "can't iterate from Float"}
        }

        // CRuby walks an Integer start up to a Float end; an Infinity end
        // walks forever (floor(Infinity) + 1 is Infinity)
        limit = #{@end} % 1 === 0 ? #{@end} + #{@excl ? 0 : 1} : Math.floor(#{@end}) + 1;

        for (i = #{@begin}; i < limit; i++) {
          block(i);
        }

        return self;
      }

      if (#{@begin}.$$is_string && #{@end}.$$is_string) {
        #{@begin.upto(@end, @excl, &block)}
        return self;
      }
    }

    current = @begin
    last    = @end

    unless current.respond_to?(:succ)
      ::Kernel.raise ::TypeError, "can't iterate from #{current.class}"
    end

    while @end.nil? || (current <=> last) < 0
      yield current

      current = current.succ
    end

    yield current if !@excl && current == last

    self
  end

  def reverse_each(&block)
    unless block_given?
      return enum_for(:reverse_each) do
        # CRuby >= 3.4 sizes the reverse walk only when it can start from
        # the end, and the message names the end value's class
        raise ::TypeError, "can't iterate from NilClass" if @end.nil?

        if `self.end.$$is_number`
          if @begin.nil?
            next ::Float::INFINITY if `Number.isFinite(self.end) && self.end % 1 === 0`
            raise ::TypeError, "can't iterate from Float"
          end
          unless `Number.isFinite(self.begin) && self.begin % 1 === 0`
            name = `Number.isInteger(self.end) ? 'Integer' : 'Float'`
            raise ::TypeError, "can't iterate from #{name}"
          end
          next size
        end

        size
      end
    end

    if @end.nil?
      ::Kernel.raise ::TypeError, "can't iterate from NilClass"
    end

    if @begin.nil?
      unless @end.is_a?(::Integer)
        ::Kernel.raise ::TypeError, "can't iterate from NilClass"
      end
      value = @end
      loop do
        yield(value)
        value -= 1
      end
    end

    if `#{@begin}.$$is_number && #{@end}.$$is_number`
      # walk backwards from the last element the forward walk would yield
      # (begin + whole steps, not the raw end when it is a Float)
      k = @excl ? (`Math.ceil(self.end - self.begin) - 1`) : (`Math.floor(self.end - self.begin)`)
      value = @begin + k
      while @begin <= value
        yield(value)
        value -= 1
      end
    else
      # non-numeric bounded ranges: the forward walk decides (and raises
      # for uniterable elements like Time/Regexp), then replay it in reverse
      to_a.reverse.each { |value| yield(value) }
    end
    self
  end

  def eql?(other)
    %x{
      if (!$is_a(other, #{::Range})) {
        return false;
      }

      return $eqeqeq(self.excl, other.excl) &&
        self.begin['$eql?'](other.begin) &&
        self.end['$eql?'](other.end);
    }
  end

  def exclude_end?
    # left in Ruby: it compiles to `return self.excl`, so a JS body is the same code
    @excl
  end

  def first(n = undefined)
    ::Kernel.raise ::RangeError, 'cannot get the minimum of beginless range' if @begin.nil?
    return @begin if `n == null`
    n = `range_count_arg(n)`
    ::Kernel.raise ::ArgumentError, 'negative array size (or size too big)' if n < 0
    super
  end

  def include?(val)
    %x{
      let $begin = self.begin,
          $end = self.end;

      // String bounds walk the successor sequence (as String#upto does, but
      // without the Enumerator and the Enumerable#any? on top of it),
      // coercing the argument with to_str first
      if ($begin.$$is_string && $end.$$is_string) {
        if (!val.$$is_string && $respond_to(val, '$to_str')) {
          val = $coerce_to_or_raise(val, Opal.String, 'to_str');
        }

        let $return = $thrower('return');

        try {
          $begin['$upto'].$$p = function $$include_str(s) {
            if ($eqeq(s, val)) {
              $return.$throw(true, false);
            }
          };

          $begin['$upto']($end, self.excl);
        } catch ($e) {
          if ($e === $return) return $e.$v;
          throw $e;
        } finally {
          $return.is_orphan = true;
        }

        return false;
      }

      // a Numeric or Time value is decided by comparison against the bounds;
      // unbounded ends simply do not constrain
      if ((val.$$is_number || $is_a(val, #{::Numeric}) || $is_a(val, #{::Time})) &&
          ($begin === nil || $end === nil ||
           $begin.$$is_number || $end.$$is_number ||
           $is_a($begin, #{::Numeric}) || $is_a($end, #{::Numeric}) ||
           $is_a($begin, #{::Time}) || $is_a($end, #{::Time}))) {
        return self['$cover?'](val);
      }

      // bounds that answer to_int (mspec's SpecVersion among them) or are
      // Times are decided by comparison too
      if (($begin !== nil || $end !== nil) &&
          ($begin === nil || $respond_to($begin, '$to_int') || $is_a($begin, #{::Time})) &&
          ($end === nil || $respond_to($end, '$to_int') || $is_a($end, #{::Time}))) {
        return self['$cover?'](val);
      }

      // beginless/endless ranges of any other element kind cannot be decided
      if ($begin === nil || $end === nil) {
        #{::Kernel.raise ::TypeError, 'cannot determine inclusion in beginless/endless ranges'};
      }

      // bounded: the successor walk decides when the elements are iterable
      // and CRuby raises when they are not
      if (!($begin.$$is_number || $begin.$$is_string || $is_a($begin, #{::Numeric}) ||
            $respond_to($begin, '$succ'))) {
        #{::Kernel.raise ::TypeError, "can't iterate from #{`self.begin`.class}"};
      }

      // super: Enumerable#include? walks with each
      return $send2(self, $find_super(self, 'include?', self['$include?'], false, true), 'include?', [val], nil);
    }
  end

  def overlap?(other)
    unless `$is_a(other, #{::Range})`
      # the message names the argument's type like CRuby's C check
      name = if `other.$$is_number`
               `Number.isInteger(other) ? 'Integer' : 'Float'`
             else
               other.class.name
             end
      ::Kernel.raise ::TypeError, "wrong argument type #{name} (expected Range)"
    end

    %x{
      let b1 = self.begin, e1 = self.end, x1 = self.excl,
          b2 = other.$begin(), e2 = other.$end(), x2 = other['$exclude_end?']();

      function is_empty(b, e, x) {
        if (b === nil || e === nil) return false;
        let c = range_compare(b, e);
        return c > 0 || (c === 0 && $truthy(x));
      }

      if (is_empty(b1, e1, x1) || is_empty(b2, e2, x2)) return false;

      if (e2 !== nil && b1 !== nil) {
        let c = range_compare(e2, b1);
        if (c < 0) return false;
        if (c === 0 && $truthy(x2)) return false;
      }

      if (b2 !== nil && e1 !== nil) {
        let c = range_compare(b2, e1);
        if (c > 0) return false;
        if (c === 0 && $truthy(x1)) return false;
      }

      return true;
    }
  end

  def last(n = undefined)
    ::Kernel.raise ::RangeError, 'cannot get the maximum of endless range' if @end.nil?
    return @end if `n == null`
    n = `range_count_arg(n)`
    ::Kernel.raise ::ArgumentError, 'negative array size' if n < 0
    to_a.last(n)
  end

  def max(n = undefined, &block)
    if `n !== undefined`
      n = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
      ::Kernel.raise ::ArgumentError, 'negative argument' if n < 0
      return [] if n == 0
      ::Kernel.raise ::RangeError, 'cannot get the maximum of endless range' if @end.nil?

      if block
        ::Kernel.raise ::RangeError, 'cannot get the maximum of beginless range with custom comparison method' if @begin.nil?
        return super(n, &block)
      end

      if `self.end.$$is_number && self.end % 1 === 0 && (self.begin === nil || (self.begin.$$is_number && self.begin % 1 === 0))`
        top = @excl ? @end - 1 : @end
        unless @begin.nil?
          return [] if @begin > top
          span = top - @begin + 1
          n = span if span < n
        end
        return Array.new(n) { |i| top - i }
      end

      if `self.begin.$$is_string && self.end.$$is_string`
        acc = []
        @begin.upto(@end, @excl) do |str|
          acc << str
          acc.shift if `acc.length` > n
        end
        return acc.reverse
      end

      # Float/Time/Array boundaries: Enumerable#max over #each, which answers
      # the TypeError CRuby raises for uniterable element classes
      return super(n, &block)
    end

    if @end.nil?
      ::Kernel.raise ::RangeError, 'cannot get the maximum of endless range'
    end

    # CRuby walks the range (Enumerable#max over #each) whenever a block
    # redefines the comparison, and when an exclusive range has no Numeric
    # end to answer `end - 1` from (range.c range_max)
    if block || (@excl && !`is_numeric_bound(self.end)`)
      ::Kernel.raise ::RangeError, 'cannot get the maximum of beginless range with custom comparison method' if @begin.nil?
      return super(&block)
    end

    cmp = @begin.nil? ? -1 : @begin <=> @end
    return nil if cmp && cmp > 0

    if @excl
      # the end is Numeric here; only an Integer answers `end - 1`, and
      # CRuby checks that before the c == 0 emptiness ((0.5...0.5).max
      # answers the TypeError, not nil)
      unless `self.end.$$is_number && self.end % 1 === 0`
        ::Kernel.raise ::TypeError, 'cannot exclude non Integer end value'
      end
      return nil if cmp == 0
      if `self.begin !== nil && !(self.begin.$$is_number && self.begin % 1 === 0)`
        ::Kernel.raise ::TypeError, 'cannot exclude end value with non Integer begin value'
      end
      @end - 1
    else
      @end
    end
  end

  def min(n = undefined, &block)
    if `n !== undefined`
      n = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
      ::Kernel.raise ::ArgumentError, 'negative argument' if n < 0
      return [] if n == 0
      ::Kernel.raise ::RangeError, 'cannot get the minimum of beginless range' if @begin.nil?

      if block
        ::Kernel.raise ::RangeError, 'cannot get the minimum of endless range with custom comparison method' if @end.nil?
        return super(n, &block)
      end

      if `self.begin.$$is_number && self.begin % 1 === 0 && (self.end === nil || (self.end.$$is_number && self.end % 1 === 0))`
        bottom = @begin
        unless @end.nil?
          top = @excl ? @end - 1 : @end
          return [] if bottom > top
          span = top - bottom + 1
          n = span if span < n
        end
        return Array.new(n) { |i| bottom + i }
      end

      if `self.begin.$$is_string`
        acc = []
        if @end.nil?
          str = @begin
          while acc.length < n
            acc << str
            str = str.succ
          end
        else
          @begin.upto(@end, @excl) do |str|
            acc << str
            break if acc.length >= n
          end
        end
        return acc
      end

      if @end.nil?
        ::Kernel.raise ::TypeError, "can't iterate from #{@begin.class}"
      end
      return super(n, &block)
    end

    if @begin.nil?
      ::Kernel.raise ::RangeError, 'cannot get the minimum of beginless range'
    end

    if block
      ::Kernel.raise ::RangeError, 'cannot get the minimum of endless range with custom comparison method' if @end.nil?
      return super(&block)
    end

    cmp = @end.nil? ? -1 : @begin <=> @end

    # an exclusive range with equal bounds is empty for any element class
    if @excl && cmp == 0
      nil
    else
      return nil if cmp && cmp > 0
      @begin
    end
  end

  def minmax(&block)
    # range.c range_minmax: no n argument, a block is a plain Enumerable
    # walk, and without one it is min and max each answering their own
    # beginless/endless TypeErrors and RangeErrors
    return super(&block) if block
    [min, max]
  end

  def size
    %x{
      var b = this.begin, e = this.end;

      if (b !== nil && e !== nil) {
        if (b.$$is_number && e.$$is_number) {
          // Ruby >= 3.4 sizes ranges by walking them, so only an Integer
          // start has an arithmetic size; a Float or Infinity start raises
          if (!Number.isFinite(b) || b % 1 !== 0) {
            $raise(Opal.TypeError, "can't iterate from Float");
          }
          if (e === Infinity) return Infinity;

          var size = #{`e` - `b`};
          if (!Number.isFinite(e) || e % 1 !== 0) {
            // a Float end spans partially between the integers
            if (size < 0) return 0;
            return this.excl ? Math.ceil(size) : Math.floor(size + 1);
          }
          if (size < 0) return 0;
          return this.excl ? size : size + 1;
        }

        // non-Numeric bounds have no arithmetic size
        return nil;
      }

      if (b === nil) {
        // beginless ranges (nil..nil included) cannot size the reverse walk
        $raise(Opal.TypeError, "can't iterate from NilClass");
      }

      // endless: an Integer start walks forever, a succ-able start has an
      // unknown size, anything else cannot start walking at all
      if (b.$$is_number) {
        if (Number.isFinite(b) && b % 1 === 0) return Infinity;
        $raise(Opal.TypeError, "can't iterate from Float");
      }

      if ($respond_to(b, '$succ')) return nil;
      $raise(Opal.TypeError, "can't iterate from " + $range_value_name(b));
    }
  end


  def step(n = undefined, &block)
    %x{
      function coerceStepSize() {
        if (n == null) {
          n = 1;
        }
        else if (!n.$$is_number) {
          n = Opal.coerce_to_or_raise(n, Opal.Integer, "to_int");
        }

        // negative steps are allowed since Ruby 3.4 (0 still raises here)
        if (n === 0) {
          #{::Kernel.raise ::ArgumentError, "step can't be 0"}
        }
      }
    }

    unless block_given?
      if @begin.nil? &&
         `!self.end.$$is_number || (n != null && !n.$$is_number)`
        # Ruby >= 3.4: a beginless range needs numeric endpoints around it
        ::Kernel.raise ::ArgumentError, '#step for non-numeric beginless ranges is meaningless'
      end

      if (@begin.is_a?(Numeric) || @begin.nil?) &&
         (@end.is_a?(Numeric) || @end.nil?) &&
         !(@begin.nil? && @end.nil?) &&
         !(@begin.nil? && @end.nil?)

        return ::Enumerator::ArithmeticSequence.new(self, n, :step)
      else
        # non-numeric ranges have no known enumerator size
        return enum_for(:step, n) { nil }
      end
    end

    if `self.begin.$$is_number` && (`self.end.$$is_number` || @end.nil?)
      if `n != null && !n.$$is_number`
        # 3.4: a non-Numeric step on a numeric range iterates via
        # value + step; Numeric#+ drives the #coerce protocol on the step
        value = @begin
        loop do
          unless @end.nil?
            break if @excl ? value >= @end : value > @end
          end
          yield(value)
          nxt = value + n
          break if nxt == value
          value = nxt
        end
      else
        `coerceStepSize()`
        %x{
          // CRuby's ruby_float_step: the count comes from
          // ruby_float_step_size (with its epsilon slack), and every value is
          // the fresh product begin + i * step clamped at the end - never an
          // accumulated sum
          var b = self.begin,
              u = n,
              fin = self.end === nil ? (u < 0 ? -Infinity : Infinity) : self.end,
              cnt, i, d;

          if (u === 0) {
            for (;;) $yield1(block, b);
          }

          cnt = float_step_size(b, fin, u, $truthy(self.excl));

          if (!isFinite(u)) {
            if (cnt) $yield1(block, b);
          }
          else {
            for (i = 0; i < cnt; i++) {
              d = i * u + b;
              if (u >= 0 ? fin < d : d < fin) d = fin;
              $yield1(block, d);
            }
          }
        }
      end
    else
      if @begin.nil?
        ::Kernel.raise ::ArgumentError, '#step iteration for beginless ranges is meaningless'
      end

      if `n != null && !n.$$is_number`
        # Ruby >= 3.4: a non-numeric step iterates through value + step,
        # with <=> deciding the direction of the walk (and whether the step
        # moves in that direction at all)
        endless = @end.nil?
        dir = nil
        unless endless
          dir = @begin <=> @end
          if dir.nil?
            ::Kernel.raise ::TypeError, "comparison of #{@begin.class} with #{@end.class} failed"
          end
        end
        value = @begin
        first = true
        loop do
          cmp = nil
          unless endless
            cmp = value <=> @end
            break if cmp.nil?
            if dir && dir < 0
              break if cmp > 0 || (@excl && cmp == 0)
            elsif dir && dir > 0
              break if cmp < 0 || (@excl && cmp == 0)
            end
          end
          if first
            first = false
            nxt = @begin + n
            scmp = @begin <=> nxt
            return self if scmp.nil? || scmp == 0
            if endless
              dir = scmp
            elsif dir != scmp && dir != 0
              return self
            end
          end
          yield(value)
          break if !endless && cmp == 0 && !@excl
          value = value + n
        end
      else
        if `n == null` && !@begin.is_a?(Numeric) && !@begin.is_a?(String)
          ::Kernel.raise ::ArgumentError, 'step is required for non-numeric ranges'
        end
        `if (n == null) n = 1`
        # a zero step on a non-numeric range simply does not iterate
        return self if n == 0
        %x{
          // fractional steps raise like CRuby does (the FIXNUM-only String
          // walk rejects any Float); integral Float steps (2.0) are
          // indistinguishable from Integer ones in JS numbers, so those
          // specs are filtered
          if (#{@begin}.$$is_string && (#{@end}.$$is_string || #{@end} === nil) && n % 1 !== 0) {
            #{::Kernel.raise ::TypeError, 'no implicit conversion of Float into String'}
          }
        }
        each_with_index do |value, idx|
          yield(value) if idx % n == 0
        end
      end
    end
    self
  end

  def %(n)
    if @begin.is_a?(Numeric) && @end.is_a?(Numeric)
      ::Enumerator::ArithmeticSequence.new(self, n, :%)
    else
      step(n)
    end
  end

  def bsearch(&block)
    %x{
      // CRuby range_bsearch dispatch: fixnum pairs walk an Integer grid, a
      // Float on either side searches the double grid, #integer?-able pairs
      // use the Ruby-operator walk, and a lone Integer side probes
      // exponentially outward; anything else raises - even with no block
      var beg = self.begin, end_ = self.end, excl = $truthy(self.excl),
          satisfied = nil, smaller = false, hit;

      function is_safe_int(v) { return v.$$is_number && Number.isSafeInteger(v); }
      function is_floaty(v) { return v.$$is_number && !(Number.isInteger(v) && Number.isFinite(v)); }
      function is_int_p(v) {
        if (v.$$is_number) return Number.isInteger(v) && Number.isFinite(v);
        if ($respond_to(v, '$integer?')) return $truthy(v['$integer?']());
        return false;
      }

      if (!((is_safe_int(beg) && is_safe_int(end_)) || is_floaty(beg) || is_floaty(end_) ||
            (is_int_p(beg) && is_int_p(end_)) ||
            (is_int_p(beg) && end_ === nil) || (beg === nil && is_int_p(end_)))) {
        $raise(Opal.TypeError, "can't do binary search for " + $range_value_name(beg));
      }

      if (block === nil) return self['$enum_for']('bsearch');

      // BSEARCH_CHECK: 0 answers the probed value, true/false pick the half,
      // and any other Numeric compares itself against zero
      function bsearch_check(val) {
        var v = block(val);
        if (v.$$is_number) {
          if (v === 0) return true;
          smaller = v < 0;
        }
        else if (v === true) { satisfied = val; smaller = true; }
        else if (v === nil || v === false) { smaller = false; }
        else if ($is_a(v, Opal.Numeric)) {
          var c = v['$<=>'](0);
          if (c === nil) {
            $raise(Opal.ArgumentError, 'comparison of ' + $range_value_name(v) + ' with 0 failed');
          }
          if (c === 0) return true;
          smaller = c < 0;
        }
        else {
          $raise(Opal.TypeError, 'wrong argument type ' + $range_value_name(v) +
            ' (must be numeric, true, false or nil)');
        }
        return false;
      }

      // the BSEARCH macro over a BigInt grid: half-open (low, high] with the
      // inclusive/exclusive end adjustment
      function bsearch_grid(low, high, conv) {
        var mid, probe;
        if (!excl) high += 1n;
        low -= 1n;
        while (low + 1n < high) {
          mid = ((high < 0n) === (low < 0n)) ? low + (high - low) / 2n : (low + high) / 2n;
          probe = conv(mid);
          if (bsearch_check(probe)) return probe;
          if (smaller) high = mid; else low = mid;
        }
        return nil;
      }

      // bsearch_integer_range: the same search through Ruby operators,
      // running while low < (low + high) / 2 with Integer#div's floor
      function bsearch_integer_range(rb, re, excl2) {
        var low = rb['$-'](1), high = excl2 ? re : re['$+'](1), mid, c;
        while (true) {
          mid = high['$+'](low)['$div'](2);
          c = low['$<=>'](mid);
          if (c === nil) {
            $raise(Opal.ArgumentError, 'comparison of ' + $range_value_name(low) +
              ' with ' + $range_value_name(mid) + ' failed');
          }
          if (!(c < 0)) break;
          if (bsearch_check(mid)) return mid;
          if (smaller) high = mid; else low = mid;
        }
        return satisfied;
      }

      // Floats are searched as their 64-bit patterns made sign-magnitude
      // integers: the double grid, adjacent doubles as neighbours
      var buf = new DataView(new ArrayBuffer(8));
      function dbl_as_i64(d) {
        buf.setFloat64(0, Math.abs(d));
        var bits = buf.getBigInt64(0);
        return d < 0 ? -bits : bits;
      }
      function i64_as_dbl(i) {
        if (i < 0n) { buf.setBigInt64(0, -i); return -buf.getFloat64(0); }
        buf.setBigInt64(0, i);
        return buf.getFloat64(0);
      }

      if (is_safe_int(beg) && is_safe_int(end_)) {
        hit = bsearch_grid(BigInt(beg), BigInt(end_), function (m) { return Number(m); });
        return hit === nil ? satisfied : hit;
      }

      if (is_floaty(beg) || is_floaty(end_)) {
        hit = bsearch_grid(
          dbl_as_i64(beg === nil ? -Infinity : beg),
          dbl_as_i64(end_ === nil ? Infinity : end_),
          i64_as_dbl);
        return hit === nil ? satisfied : hit;
      }

      if (is_int_p(beg) && is_int_p(end_)) {
        return bsearch_integer_range(beg, end_, excl);
      }

      if (is_int_p(beg) && end_ === nil) {
        // endless: probe beg + 1, beg + 2, beg + 4, ... until the block goes
        // true, then search the found interval inclusively. Past the safe
        // integer horizon the doubling hands over to the double grid (an
        // integral-valued Float begin, like -0.0, is a CRuby Float and
        // takes its grid branch; JS cannot tell the two apart)
        var diff = 1, m, h;
        for (;;) {
          m = beg['$+'](diff);
          if (bsearch_check(m)) return m;
          if (smaller) {
            if (is_safe_int(beg) && is_safe_int(m)) {
              h = bsearch_grid(BigInt(beg), BigInt(m), function (x) { return Number(x); });
              return h === nil ? satisfied : h;
            }
            return bsearch_integer_range(beg, m, false);
          }
          if (m.$$is_number && !Number.isSafeInteger(m)) break;
          diff = diff * 2;
          beg = m;
        }
        hit = bsearch_grid(dbl_as_i64(m), dbl_as_i64(Infinity), i64_as_dbl);
        return hit === nil ? satisfied : hit;
      }

      if (beg === nil && is_int_p(end_)) {
        diff = -1;
        for (;;) {
          m = end_['$+'](diff);
          if (bsearch_check(m)) return m;
          if (!smaller) {
            if (is_safe_int(m) && is_safe_int(end_)) {
              h = bsearch_grid(BigInt(m), BigInt(end_), function (x) { return Number(x); });
              return h === nil ? satisfied : h;
            }
            return bsearch_integer_range(m, end_, false);
          }
          if (m.$$is_number && !Number.isSafeInteger(m)) break;
          diff = diff * 2;
          end_ = m;
        }
        hit = bsearch_grid(dbl_as_i64(-Infinity), dbl_as_i64(m), i64_as_dbl);
        return hit === nil ? satisfied : hit;
      }

      $raise(Opal.TypeError, "can't do binary search for " + $range_value_name(beg));
    }
  end

  def to_s
    %x{
      let $begin = self.begin,
          $end = self.end;

      return ($begin === nil ? '' : $begin['$to_s']()) +
        ($truthy(self.excl) ? '...' : '..') +
        ($end === nil ? '' : $end['$to_s']());
    }
  end

  def inspect
    %x{
      let $begin = self.begin,
          $end = self.end;

      // CRuby range_format: a nil bound prints nothing unless BOTH bounds
      // are nil, in which case each NilClass name shows ("nil..nil")
      var both_nil = $begin === nil && $end === nil;

      return ($begin === nil && !both_nil ? '' : $begin['$inspect']()) +
        ($truthy(self.excl) ? '...' : '..') +
        ($end === nil && !both_nil ? '' : $end['$inspect']());
    }
  end

  def marshal_load(args)
    @begin = args[:begin]
    @end = args[:end]
    @excl = args[:excl]
  end

  def hash
    # left in Ruby: a JS body measured the same, the cost is Array#hash
    [::Range, @begin, @end, @excl].hash
  end

  alias == eql?
  alias entries to_a
  alias member? include?
end
