# helpers: truthy, eqeq, eqeqeq, rb_gt, rb_lt, is_a, thrower, find_super, send2, coerce_to_or_raise, respond_to, raise
# backtick_javascript: true
# use_strict: true

require 'corelib/enumerable'

class ::Range
  include ::Enumerable

  `self.$$prototype.$$is_range = true`

  attr_reader :begin, :end

  def initialize(first, last, exclude = false)
    ::Kernel.raise ::NameError, "'initialize' called twice" if @begin
    ::Kernel.raise ::ArgumentError, 'bad value for range' unless first <=> last || first.nil? || last.nil?

    @begin = first
    @end   = last
    @excl  = exclude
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
  }

  def count(&block)
    if !block_given? && `is_infinite(self)`
      return ::Float::INFINITY
    end
    super
  end

  def to_a
    ::Kernel.raise ::TypeError, 'cannot convert endless range to an array' if `is_infinite(self)`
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
    to_a.last(n)
  end

  def max(n = undefined, &block)
    if `n !== undefined`
      n = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
      ::Kernel.raise ::ArgumentError, 'negative argument' if n < 0
      return [] if n == 0
      ::Kernel.raise ::RangeError, 'cannot get the maximum of endless range' if @end.nil?

      if block
        ::Kernel.raise ::RangeError, 'cannot get the maximum of beginless range' if @begin.nil?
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

    if block
      ::Kernel.raise ::RangeError, 'cannot get the maximum of beginless range' if @begin.nil?
      return super(&block)
    end

    cmp = @begin.nil? ? -1 : @begin <=> @end

    if @excl
      # an empty exclusive range answers nil without iterating, for any
      # element class (Ruby >= 4.0)
      return nil if cmp && cmp >= 0
      if `self.end.$$is_number && self.end % 1 === 0`
        @end - 1
      elsif `self.begin.$$is_string && self.end.$$is_string`
        last = nil
        @begin.upto(@end, true) { |str| last = str }
        last
      elsif `self.begin !== nil && $respond_to(self.begin, '$succ')`
        # bounded iterable elements: the forward walk gives the last value
        # (and raises the TypeError CRuby does for uniterable elements)
        last = nil
        each { |value| last = value }
        last
      else
        ::Kernel.raise ::TypeError, 'cannot exclude non Integer end value'
      end
    else
      return nil if cmp && cmp > 0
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
        ::Kernel.raise ::RangeError, 'cannot get the minimum of endless range' if @end.nil?
        return super(n, &block)
      end

      if `self.begin.$$is_number && self.begin % 1 === 0`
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
      ::Kernel.raise ::RangeError, 'cannot get the minimum of endless range' if @end.nil?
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

  def minmax(n = undefined, &block)
    if `n !== undefined`
      [min(n), max(n)]
    elsif block
      if @begin.nil? || @end.nil?
        ::Kernel.raise ::RangeError, 'cannot iterate an unbounded range with a block'
      end
      super(&block)
    else
      [min, max]
    end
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


  def step(n = undefined)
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
        # endless ranges (nil end) iterate until the block breaks; the values
        # are computed independently (begin + i * n) like CRuby does
        i = 0
        loop do
          current = @begin + i * n
          unless @end.nil?
            if n > 0
              break if @excl ? current >= @end : current > @end
            else
              break if @excl ? current <= @end : current < @end
            end
          end
          yield(current)
          i += 1
        end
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
        `if (n == null) n = 1`
        # a zero step on a non-numeric range simply does not iterate
        return self if n == 0
        %x{
          // fractional steps raise like CRuby does; integral Float steps
          // (2.0) are indistinguishable from Integer ones in JS numbers, so
          // those specs are filtered
          if (#{@begin}.$$is_string && (#{@end}.$$is_string || #{@end} === nil) && n % 1 !== 0) {
            #{::Kernel.raise ::TypeError, 'no implicit conversion to float from string'}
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
    # a range whose bounds are neither Numeric nor nil raises even before
    # handing back an Enumerator; nil bounds keep the Enumerator path
    unless (`self.begin === nil || self.begin.$$is_number`) &&
           (`self.end === nil || self.end.$$is_number`)
      ::Kernel.raise ::TypeError, "can't do binary search for #{@begin.class}"
    end

    return enum_for(:bsearch) unless block_given?

    if `is_infinite(self) && (self.begin.$$is_number || self.end.$$is_number)`
      ::Kernel.raise ::NotImplementedError, "Can't #bsearch an infinite range"
    end

    to_a.bsearch(&block)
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

      return ($begin === nil ? '' : $begin['$inspect']()) +
        ($truthy(self.excl) ? '...' : '..') +
        ($end === nil ? '' : $end['$inspect']());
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
