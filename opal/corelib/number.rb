# backtick_javascript: true
# use_strict: true
# helpers: coerce_to_or_raise, eqeq, truthy, send2, find_super

require 'corelib/numeric'

class ::Number < ::Numeric
  ::Opal.bridge(`Number`, self)
  `Opal.prop(self.$$prototype, '$$is_number', true)`
  `self.$$is_number_class = true`
  `var number_id_map = new Map()`

  %x{
    // Ruby's bitwise operators run on arbitrary-precision two's complement
    // numbers while JavaScript coerces both sides to signed int32. The plain
    // JavaScript operators stay exact while both sides fit in that window;
    // anything wider answers through BigInt.
    function bitwise_safe(a, b) {
      return a >= -0x80000000 && a <= 0x7fffffff &&
             b >= -0x80000000 && b <= 0x7fffffff;
    }
  }

  class << self
    def allocate
      ::Kernel.raise ::TypeError, "allocator undefined for #{name}"
    end

    undef :new
  end

  def coerce(other)
    # CRuby's rb_int_coerce: a Numeric other answers [other, self] as-is;
    # everything else goes through Kernel.Float, which raises its own
    # TypeError ("can't convert X into Float") or the bad-String
    # ArgumentError. Rational reaches that arm too - rb_to_float converts it.
    return [other, self] if `other.$$is_number`
    [`#{::Kernel.Float(other)}`, self]
  end

  def __id__
    %x{
      // Binary-safe integers
      if (self|0 === self) {
        return (self * 2) + 1;
      }
      else {
        if (number_id_map.has(self)) {
          return number_id_map.get(self);
        }
        var id = Opal.uid();
        number_id_map.set(self, id);
        // (the id -> number back-reference ObjectSpace._id2ref reads)
        (Opal.number_id_back || (Opal.number_id_back = new Map())).set(id, self);
        return id;
      }
    }
  end

  def hash
    %x{
      // Binary-safe integers
      if (self|0 === self) {
        return #{__id__}
      }
      else {
        return self.toString().$hash();
      }
    }
  end

  def +(other)
    %x{
      if (other.$$is_number) {
        return self + other;
      }
      else {
        return #{__coerced__ :+, other};
      }
    }
  end

  def -(other)
    %x{
      if (other.$$is_number) {
        return self - other;
      }
      else {
        return #{__coerced__ :-, other};
      }
    }
  end

  def *(other)
    %x{
      if (other.$$is_number) {
        return self * other;
      }
      else {
        return #{__coerced__ :*, other};
      }
    }
  end

  def /(other)
    %x{
      if (other.$$is_number) {
        // JavaScript's / is CRuby's Float#/; Integer#/ is floor division
        // and raises ZeroDivisionError on a zero, but a whole-valued Float
        // IS the same Double (1.0/3 must answer 0.33333...), so the Integer
        // answers sit in the whole-valued filter family (spec/filters/
        // unsupported/integer.rb).
        return self / other;
      }
      else {
        return #{__coerced__ :/, other};
      }
    }
  end

  # CRuby's fdiv is FLOAT division - no floor, no ZeroDivisionError (1.fdiv(0)
  # answers Infinity). Number#/ floors, so fdiv cannot be an alias of it.
  def fdiv(other)
    if `other.$$is_number`
      return `Number(self) / other`
    end
    unless other.respond_to?(:coerce, true)
      ::Kernel.raise ::TypeError, "#{other} can't be coerced into #{self.class}"
    end
    coerced = other.coerce(self)
    unless coerced.is_a?(::Array) && coerced.length == 2
      ::Kernel.raise ::TypeError, 'coerce must return [x, y]'
    end
    a, b = coerced
    a.fdiv(b)
  end

  def %(other)
    %x{
      if (other.$$is_number) {
        if (other == -Infinity) {
          return other;
        }
        else if (other == 0) {
          #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'};
        }
        else if (other < 0 || self < 0) {
          // CRuby flodivmod: one fmod plus a single sign correction.
          // Re-running % after the correction zeroes large operands
          // (-1.0 % 1.8e19 answered 0 through the rounding loss). A fresh
          // -0 from non-zero operands (-8 % 2) is Integer 0; a -0 that only
          // travelled through (self === -0) stays, as CRuby's Float answers.
          var m = self % other;
          if (m !== 0 && m * other < 0) m += other;
          return m === 0 && self !== 0 ? 0 : m;
        }
        else {
          return self % other;
        }
      }
      else {
        return #{__coerced__ :%, other};
      }
    }
  end

  # CRuby rejects Float arguments to & | ^ with the coerce TypeError
  # (rb_num_coerce_bin - there is no float bitwise coercion); the BigInt
  # path keeps arbitrary-precision two's-complement semantics past int32.
  def &(other)
    return __coerced__(:&, other) unless `other.$$is_number`
    unless `Number.isInteger(other)`
      ::Kernel.raise ::TypeError, "#{other} can't be coerced into #{self.class}"
    end
    if `bitwise_safe(self, other)`
      return `self & other`
    end
    if `Number.isInteger(self) && Number.isInteger(other)`
      return `Number(BigInt(self) & BigInt(other))`
    end
    `self & other`
  end

  def |(other)
    return __coerced__(:|, other) unless `other.$$is_number`
    unless `Number.isInteger(other)`
      ::Kernel.raise ::TypeError, "#{other} can't be coerced into #{self.class}"
    end
    if `bitwise_safe(self, other)`
      return `self | other`
    end
    if `Number.isInteger(self) && Number.isInteger(other)`
      return `Number(BigInt(self) | BigInt(other))`
    end
    `self | other`
  end

  def ^(other)
    return __coerced__(:^, other) unless `other.$$is_number`
    unless `Number.isInteger(other)`
      ::Kernel.raise ::TypeError, "#{other} can't be coerced into #{self.class}"
    end
    if `bitwise_safe(self, other)`
      return `self ^ other`
    end
    if `Number.isInteger(self) && Number.isInteger(other)`
      return `Number(BigInt(self) ^ BigInt(other))`
    end
    `self ^ other`
  end

  def <(other)
    %x{
      if (other.$$is_number) {
        return self < other;
      }
      else {
        return #{__coerced__ :<, other};
      }
    }
  end

  def <=(other)
    %x{
      if (other.$$is_number) {
        return self <= other;
      }
      else {
        return #{__coerced__ :<=, other};
      }
    }
  end

  def >(other)
    %x{
      if (other.$$is_number) {
        return self > other;
      }
      else {
        return #{__coerced__ :>, other};
      }
    }
  end

  def >=(other)
    %x{
      if (other.$$is_number) {
        return self >= other;
      }
      else {
        return #{__coerced__ :>=, other};
      }
    }
  end

  # Compute the result of the spaceship operator inside its own function so it
  # can be optimized despite a try/finally construct.
  %x{
    var spaceship_operator = function(self, other) {
      if (other.$$is_number) {
        if (isNaN(self) || isNaN(other)) {
          return nil;
        }

        if (self > other) {
          return 1;
        } else if (self < other) {
          return -1;
        } else {
          return 0;
        }
      }
      else {
        // An infinite self compares through the other's #infinite? before any
        // coercion: (Infinity <=> obj_with_infinite_1) is 0 in CRuby.
        if (!isFinite(self) && !isNaN(self) &&
            other['$respond_to?'] && other['$respond_to?']('infinite?')) {
          var inf = other['$infinite?']();
          var sign = self > 0 ? 1 : -1;
          if (inf === 1 || inf === -1) {
            if (inf === sign) {
              return 0;
            }
            return inf === 1 ? -1 : 1;
          }
          return sign;
        }
        return #{__coerced__ :<=>, `other`};
      }
    }

    // CRuby rounds the SHORTEST round-trip decimal of the double, not the
    // binary value: 5.55.round(1) is a decimal tie and answers 5.6 even
    // though the exact binary value is 5.5499998...; 767573.187585 is a tie
    // for half: :down too. So the digits of String(value) are cut at the
    // requested precision and the tail compared with 5000...; the mode picks
    // the side of a tie (0 up = away from zero, 1 down, 2 even).
    var round_decimal = function(value, ndigits, mode) {
      var neg = value < 0;
      var s = String(neg ? -value : value);
      var eidx = s.indexOf('e'), mant = s, exp10 = 0;
      if (eidx >= 0) {
        mant = s.slice(0, eidx);
        exp10 = parseInt(s.slice(eidx + 1), 10);
      }
      var dot = mant.indexOf('.');
      var digits = mant.replace('.', '');
      var dot_pos = (dot < 0 ? mant.length : dot) + exp10;
      var cut = dot_pos + ndigits;

      if (cut >= digits.length) {
        // exact at the requested precision
        return value;
      }

      var kept, tail;
      if (cut > 0) {
        kept = digits.slice(0, cut);
        tail = digits.slice(cut);
      } else {
        kept = '';
        tail = '0'.repeat(-cut) + digits;
      }

      var cmp = 0;
      for (var i = 0; i < tail.length; i++) {
        var d = tail.charCodeAt(i) - 48, h = i === 0 ? 5 : 0;
        if (d !== h) {
          cmp = d > h ? 1 : -1;
          break;
        }
      }

      var away = cmp > 0;
      if (cmp === 0) {
        if (mode === 1) {
          away = false;
        } else if (mode === 2) {
          var last = kept.length ? kept.charCodeAt(kept.length - 1) - 48 : 0;
          away = last % 2 === 1;
        } else {
          away = true;
        }
      }

      var k = kept === '' ? 0n : BigInt(kept);
      if (away) {
        k += 1n;
      }
      var res = parseFloat(k.toString() + 'e' + (dot_pos - cut));
      return neg ? -res : res;
    };
  }

  def <=>(other)
    `spaceship_operator(self, other)`
  rescue ::ArgumentError
    nil
  end

  # Ruby's shift contract (ruby/spec): a left shift of a non-zero number
  # wider than 2**32 bits is a RangeError, a right shift wider than the
  # number answers 0 (or -1, keeping the sign), and negative counts flip
  # direction. Within range, an integer shift is a multiply or a
  # floor-divide by a power of two: plain JS shifts wrap their width at
  # 32 bits, which turns 1 << 31 into -2147483648.
  %x{
    var shift_number = function(n, count, left) {
      if (count < 0) { count = -count; left = !left; }
      if (n === 0) return 0;
      if (count >= 4294967296) { // 2**32, the spec's non-CRuby limit
        if (left) #{::Kernel.raise ::RangeError, 'shift width too big'};
        return n < 0 ? -1 : 0;
      }
      var factor = Math.pow(2, count);
      if (left) return n * factor;
      if (!isFinite(factor)) return n < 0 ? -1 : 0;
      return Math.floor(n / factor);
    }
  }

  def <<(count)
    count = `$coerce_to_or_raise(#{count}, Opal.Integer, "to_int")`

    `shift_number(self, count, true)`
  end

  def >>(count)
    count = `$coerce_to_or_raise(#{count}, Opal.Integer, "to_int")`

    `shift_number(self, count, false)`
  end

  %x{
    // Integer#[] family, ported from numeric.c's int_aref/int_aref1/
    // int_aref2 + bignum.c's big_shift2 guards (probed against CRuby 4.0.9):
    //
    // - A Range passes its bounds to rb_int_minus/rb_int_lshift UNCOERCED:
    //   a Float bound rides through to rb_big2ig, which raises
    //   FloatDomainError naming the sign ("Infinity", "-Infinity", "NaN")
    //   or truncates (8[..3.9] hits bit 3 - the infinity ArgumentError).
    //   The 1- and 2-argument forms DO coerce (rb_to_int), so a boxed
    //   Number answers the to_int TypeError there while a primitive's
    //   non-finite value reaches rb_big2ig's FloatDomainError.
    // - A right shift wider than the value answers 0/-1 without shifting
    //   (big_shift3's right-shift branch) - but only after generate_mask
    //   has run, whose 1 << len raises RangeError 'shift width too big'
    //   past size_t max and dies NoMemoryError past 2**53 bits.
    // - A negative len is legal: rb_int_lshift(1, -n) is 1 >> n, so the
    //   mask is -1 and the slice is the unmasked shift answer (which is
    //   why the reversed range 333[4..1] answers 20). The SHIFT side of
    //   that (rb_int_rshift with a negative count) is a left shift with
    //   the same width guard - 333[4..1]'s 4 is tiny, 1[-2**70, -1] is not.
    function int_shift_width(v) {
      if (typeof v === 'bigint') {
        if (v > 9007199254740991n || v < -9007199254740991n) return Infinity;
        return Number(v);
      }
      if (v !== v) return NaN;
      if (v === Infinity || v === -Infinity) return v;
      if (Math.abs(v) > 9007199254740991) return Infinity;
      return Math.trunc(v);
    }

    function int_fde(v) {
      #{::Kernel.raise ::FloatDomainError, `v === -Infinity ? '-Infinity' : (v !== v ? 'NaN' : 'Infinity')`};
    }

    function big_bit_length(b) {
      b = b < 0n ? ~b : b;
      return b === 0n ? 0 : b.toString(2).length;
    }

    // rb_fix_aref/rb_big_aref (the one-bit form): (num >> i) & 1. A width
    // past the value answers 0 (or 1 for the sign bits of a negative
    // number) without shifting, and no left-shift guard applies - even a
    // bignum index is answerable (1[2**70] is 0).
    function bit_shift_at(num, i) {
      var w = int_shift_width(i);
      var bv = Number.isInteger(num) ? BigInt(num) : BigInt(Math.trunc(num));
      if (bv >= 0n) {
        if (big_bit_length(bv) <= w) return 0;
      } else {
        if (big_bit_length(~bv) <= w) return 1;
      }
      return Number((bv >> BigInt(w)) & 1n);
    }

    // int_aref2(num, beg, len): rb_int_rshift(num, beg) & ((1 << len) - 1),
    // the whole walk in BigInt - the answer is a fixnum exactly when the
    // mask (or -1) lets it be one. CRuby's order of raises: the rshift
    // runs first (its rb_to_int answers the FloatDomainError for a raw
    // non-finite, and 0/-1 for a huge finite count), then generate_mask
    // (RangeError past size_t, and past 2**53 bits CRuby's allocation
    // simply dies NoMemoryError). A negative len means mask -1: the
    // unmasked shift answer (which is why the reversed 333[4..1] is 20).
    function int_aref2(value, beg, len) {
      if (beg !== beg) int_fde(beg);
      if (beg === Infinity || beg === -Infinity) int_fde(beg);
      if (len !== len) int_fde(len);
      if (len === Infinity || len === -Infinity) int_fde(len);
      var bv = Number.isInteger(value) ? BigInt(value) : BigInt(Math.trunc(value));
      var bw = int_shift_width(beg);
      var bn;
      if (bw >= 0) {
        if (bv >= 0n) {
          bn = big_bit_length(bv) <= bw ? 0n : bv >> BigInt(bw);
        } else {
          bn = big_bit_length(~bv) <= bw ? -1n : bv >> BigInt(bw);
        }
      } else {
        if (-bw >= 0x10000000000000000)
          #{::Kernel.raise ::RangeError, 'shift width too big'};
        if (big_bit_length(bv) - bw > 200000)
          #{::Kernel.raise ::NoMemoryError, 'failed to allocate memory'};
        bn = bv << -BigInt(bw);
      }
      var lw = int_shift_width(len);
      if (lw < 0) {
        if (big_bit_length(bn) > 53)
          #{::Kernel.raise ::NoMemoryError, 'failed to allocate memory'};
        return Number(bn);
      }
      if (lw >= 0x10000000000000000)
        #{::Kernel.raise ::RangeError, 'shift width too big'};
      if (lw >= 53 && bn >= 0n && big_bit_length(bn) < lw) {
        if (big_bit_length(bn) > 53)
          #{::Kernel.raise ::NoMemoryError, 'failed to allocate memory'};
        return Number(bn);
      }
      if (lw >= 53) #{::Kernel.raise ::NoMemoryError, 'failed to allocate memory'};
      var r = bn & ((1n << BigInt(lw)) - 1n);
      if (big_bit_length(r) > 53)
        #{::Kernel.raise ::NoMemoryError, 'failed to allocate memory'};
      return Number(r);
    }
  }

  # Integer#[]'s 1- and 2-argument forms run their arguments through
  # rb_to_int. A primitive Number truncates there (CRuby's NUM2INT does
  # the same); a boxed one answers through its real to_int (or the
  # coercion TypeError). A non-finite primitive rides through to
  # rb_big2ig's FloatDomainError - fde_for below.
  def to_int!(value)
    # CRuby's rb_to_int truncates a Number primitive (NUM2INT's
    # rb_big2ig); a boxed one answers through its own to_int, and
    # anything else through the coercion TypeError.
    return `#{value} < 0 ? Math.ceil(#{value}) : Math.floor(#{value})` if `#{value}.$$is_number`
    `$coerce_to_or_raise(#{value}, Opal.Integer, "to_int")`
  end

  # rb_big2ig's answer for a non-finite index, naming the sign.
  def fde_for(value)
    if `value === -Infinity`
      ::Kernel.raise ::FloatDomainError, '-Infinity'
    elsif `value !== value`
      ::Kernel.raise ::FloatDomainError, 'NaN'
    else
      ::Kernel.raise ::FloatDomainError, 'Infinity'
    end
  end

  def [](bit, length = undefined)
    if `#{bit}.$$is_range`
      x = bit.begin
      y = bit.end

      # Range.new itself rejects a NaN endpoint before we are ever called
      # ("bad value for range"); comparing one would be a FloatDomainError.
      if `#{x} !== #{x}` || `#{y} !== #{y}`
        ::Kernel.raise ::ArgumentError, 'bad value for range'
      end

      if x.nil?
        # int_aref1's beginless arm: num_negative_p(end) answers 0; else
        # the mask covers bits 0..end (end + 1 unless exclude_end) and any
        # hit in it means the infinite high bits - the ArgumentError.
        if y.nil?
          # (nil..nil): CRuby probes num_negative_p(nil) - the comparison
          # fails before any mask is built.
          ::Kernel.raise ::ArgumentError, 'comparison of NilClass with 0 failed'
        end
        ey = y
        if `#{ey} === Infinity` || `#{ey} === -Infinity` || `#{ey} !== #{ey}`
          fde_for(ey)
        end
        if `#{ey} < 0`
          return 0
        end
        e = to_int!(ey)
        m = `#{bit.exclude_end?} ? e : e + 1`
        if `int_aref2(self, 0, m) !== 0`
          ::Kernel.raise ::ArgumentError,
            'The beginless range for Integer#[] results in infinity'
        end
        return 0
      end

      # compare_indexes (range.c's r_less): <=> answers nil -> INT_MAX,
      # which falls to the endless/rshift arm. (Opal's nil does not answer
      # <=> the way CRuby's does, so the nil comparison fails here with
      # CRuby's message rather than nil <=>'s NoMethodError.)
      c = x <=> y
      if c.nil? && !y.nil?
        ::Kernel.raise ::ArgumentError,
          "comparison of #{x.class} with #{y.class} failed"
      end
      if `y != null && #{c} < 0`
        len = `#{y} - #{x}` + (bit.exclude_end? ? 0 : 1)
        return `int_aref2(self, #{x}, len)`
      end
      if `#{c} === 0`
        if bit.exclude_end?
          return 0
        end
        return `int_aref2(self, #{x}, 1)`
      end
      # endless (and reversed-with-nil-end): rb_int_rshift(num, beg), the
      # len -1 mask (-1 = keep everything) standing in for the shift.
      `int_aref2(self, #{x}, -1)`
    else
      if `length === undefined || length === nil`
        bit = to_int!(bit)
        if `bit !== bit` || `bit === Infinity` || `bit === -Infinity`
          fde_for(bit)
        end
        if `bit < 0`
          return 0
        end
        `bit_shift_at(self, bit)`
      else
        bit = to_int!(bit)
        length = to_int!(length)
        if `bit !== bit` || `bit === Infinity` || `bit === -Infinity`
          fde_for(bit)
        end
        if `length !== length` || `length === Infinity` || `length === -Infinity`
          fde_for(length)
        end
        `int_aref2(self, #{bit}, length)`
      end
    end
  end

  def +@
    `+self`
  end

  def -@
    `-self`
  end

  def ~
    %x{
      if (Number.isInteger(self) &&
          (self < -0x80000000 || self > 0x7fffffff)) {
        return Number(~BigInt(self));
      }
      return ~self;
    }
  end

  %x{
    // Integer exponentiation stays exact up to the double horizon: the
    // BigInt square-and-multiply loop below answers Number(r) for anything
    // representable. CRuby computes bignum results far past that (a 3e9-bit
    // answer just runs slowly) but raises "exponent is too large" somewhere
    // between 3e9 and 2.7e10 result bits - Opal keeps that guard and answers
    // Infinity for the bignum results it cannot represent at all.
    function intpow_checked(base, exp) {
      var neg = base < 0;
      var b = neg ? -BigInt(base) : BigInt(base);
      if (b === 1n) return (neg && exp % 2 !== 0) ? -1 : 1;
      if (b.toString(2).length * Math.abs(exp) > 1e10) {
        #{::Kernel.raise ::ArgumentError, 'exponent is too large'};
      }
      var LIMIT = 1n << 1024n;
      var r = 1n, x = b, n = BigInt(exp);
      while (n > 0n) {
        if (n & 1n) r *= x;
        n >>= 1n;
        if (n > 0n) x *= x;
        if (r > LIMIT || x > LIMIT) return neg && (exp % 2 !== 0) ? -Infinity : Infinity;
      }
      var res = Number(r);
      return neg && (exp % 2 !== 0) ? -res : res;
    }
  }

  def **(other)
    if `other.$$is_number`
      # The exact square-and-multiply path belongs to integer BASES only
      # (numeric.c routes a Float base to flo_pow even for an Integer
      # exponent - 278202.292871 ** 2 is a Float; going through
      # intpow_checked died in BigInt with "not an integer" and broke
      # Numeric#abs2).
      if `Number.isInteger(other) && Number.isInteger(self)`
        if `self == 0`
          if `other < 0`
            # CRuby answers ZeroDivisionError for 0 ** -1 and INFINITY for
            # 0 ** -1.0; Opal cannot tell the two whole-valued primitives
            # apart (the -1.0 pin is the filtered whole-valued class gap).
            ::Kernel.raise ::ZeroDivisionError, 'divided by 0'
          elsif `other == 0`
            return 1
          else
            return 0
          end
        elsif `self == 1`
          return 1
        elsif `other > 0`
          return `intpow_checked(self, other)`
        elsif `other == 0`
          return 1
        else
          # Negative exponents answer Rationals, like CRuby (5 ** -1 is
          # (1/5); (-1) ** bignum keeps its parity through Rational's path).
          return ::Rational.new(self, 1)**other
        end
      elsif `Number.isInteger(other)`
        # An Integer exponent on a fractional base is flo_pow in CRuby
        # (278202.292871 ** 2 stays a Float); the negative-base Complex
        # arm below must not claim it.
        return `Math.pow(self, other)`
      elsif self < 0 && (::Float === other || ::Rational === other)
        return ::Complex.new(self, 0)**other.to_f
      elsif ::Rational === other
        if `Number.isInteger(self)` && other.denominator == 1
          return ::Rational.new(self, 1)**other
        end
        # A fractional Rational exponent answers a Float in CRuby
        # (9 ** Rational(1,2) is 3.0); going through Rational#** instead
        # would bounce to_f back into this method forever.
        return `Math.pow(self, #{other.to_f})`
      else
        return `Math.pow(self, other)`
      end
    end
    __coerced__ :**, other
  end

  def ==(other)
    %x{
      if (other.$$is_number) {
        return self.valueOf() === other.valueOf();
      }
      else if (#{other.respond_to? :==}) {
        return #{other == self} ? true : false;
      }
      else {
        return false;
      }
    }
  end

  alias === ==

  def abs
    `Math.abs(self)`
  end

  def abs2
    `Math.abs(self * self)`
  end

  def allbits?(mask)
    mask = `$coerce_to_or_raise(mask, Opal.Integer, "to_int")`
    # (the comparison goes through Integer#&: the JavaScript operator would
    # coerce a mask past 2**31 to int32)
    (self & mask) == mask
  end

  def anybits?(mask)
    mask = `$coerce_to_or_raise(mask, Opal.Integer, "to_int")`
    (self & mask) != 0
  end

  def angle
    return self if nan?

    %x{
      if (self == 0) {
        if (1 / self > 0) {
          return 0;
        }
        else {
          return Math.PI;
        }
      }
      else if (self < 0) {
        return Math.PI;
      }
      else {
        return 0;
      }
    }
  end

  def bit_length
    unless ::Integer === self
      ::Kernel.raise ::NoMethodError.new("undefined method `bit_length` for #{self}:Float", 'bit_length')
    end

    if `self === 0 || self === -1`
      return 0
    end

    # The old int32 loop (>>>= truncates) answered 32-bit positions for any
    # bignum. BigInt reads the exact digit length of the stored double.
    `(() => { var v = self < 0 ? ~BigInt(self) : BigInt(self); return v.toString(2).length; })()`
  end

  # CRuby 4.1: the popcount, undefined (ArgumentError) for negatives - not
  # the two's-complement width count. BigInt covers the doubles past 2**53;
  # Infinity/NaN take the FloatDomainError the other BigInt readers raise.
  def bit_count
    unless ::Integer === self
      ::Kernel.raise ::NoMethodError.new("undefined method 'bit_count' for an instance of Float", 'bit_count')
    end

    if `self < 0`
      ::Kernel.raise ::ArgumentError.new('bit_count is undefined for negative integers')
    end

    if `self === Infinity || self === -Infinity || self !== self`
      ::Kernel.raise ::FloatDomainError.new('Infinity')
    end

    `(() => { var v = BigInt(self).toString(2); return v.length - (v.replace(/0/g, "")).length; })()`
  end

  def ceil(ndigits = 0)
    %x{
      var f = #{to_f};

      if (f % 1 === 0 && ndigits >= 0) {
        return f;
      }

      var result;
      if (ndigits >= 0) {
        var factor = Math.pow(10, ndigits);
        result = Math.ceil(f * factor) / factor;
      } else {
        // Divide by a positive power: Math.pow(10, -20) is not exact and
        // 1 / it answers 99999999999999980000 instead of 10**20.
        var scale = Math.pow(10, -ndigits);
        result = Math.ceil(f / scale) * scale;
      }

      if (f % 1 === 0) {
        result = Math.round(result);
      }

      return result;
    }
  end

  def chr(encoding = undefined)
    %x{
      var value = self.valueOf();
      // CRuby names real Bignums (past the machine long) "bignum out of
      // char range"; safe-integer values name the number.
      if (!Number.isSafeInteger(value))
        #{::Kernel.raise ::RangeError, 'bignum out of char range'};
      if (typeof value === 'bigint' || !Number.isInteger(value) || value < 0)
        #{::Kernel.raise ::RangeError, `String(value) + ' out of char range'`};

      if (encoding !== undefined && encoding !== nil) {
        return #{::Encoding.find(`encoding`).chr(`value`)};
      }
      return #{::Encoding.chr(`value`)};
    }
  end

  def denominator
    if nan? || infinite?
      1
    else
      super
    end
  end

  def downto(stop, &block)
    unless block_given?
      return enum_for(:downto, stop) do
        ::Kernel.raise ::ArgumentError, "comparison of #{self.class} with #{stop.class} failed" unless ::Numeric === stop
        stop > self ? 0 : self - stop + 1
      end
    end

    %x{
      if (!stop.$$is_number) {
        #{::Kernel.raise ::ArgumentError, "comparison of #{self.class} with #{stop.class} failed"}
      }
      for (var i = self; i >= stop; i--) {
        block(i);
      }
    }

    self
  end

  def equal?(other)
    self == other || `isNaN(self) && isNaN(other)`
  end

  def even?
    `self % 2 === 0`
  end

  def floor(ndigits = 0)
    %x{
      var f = #{to_f};

      if (f % 1 === 0 && ndigits >= 0) {
        return f;
      }

      var result;
      if (ndigits >= 0) {
        var factor = Math.pow(10, ndigits);
        result = Math.floor(f * factor) / factor;
      } else {
        var scale = Math.pow(10, -ndigits);
        result = Math.floor(f / scale) * scale;
      }

      if (f % 1 === 0) {
        result = Math.round(result);
      }

      return result;
    }
  end

  def gcd(other)
    unless ::Integer === other
      ::Kernel.raise ::TypeError, 'not an integer'
    end

    %x{
      var min = Math.abs(self),
          max = Math.abs(other);

      while (min > 0) {
        var tmp = min;

        min = max % min;
        max = tmp;
      }

      return max;
    }
  end

  def gcdlcm(other)
    [gcd(other), lcm(other)]
  end

  def integer?
    `self % 1 === 0`
  end

  def is_a?(klass)
    %x{
      // the Ruby body repeated the Integer check twice
      if ($eqeq(klass, #{::Integer}) && $truthy(#{::Integer}['$==='](self))) return true;
      if ($eqeq(klass, #{::Float}) && $truthy(#{::Float}['$==='](self))) return true;
      return $send2(self, $find_super(self, 'is_a?', self['$is_a?'], false, true), 'is_a?', [klass], nil);
    }
  end

  def instance_of?(klass)
    %x{
      if ($eqeq(klass, #{::Integer}) && $truthy(#{::Integer}['$==='](self))) return true;
      if ($eqeq(klass, #{::Float}) && $truthy(#{::Float}['$==='](self))) return true;
      return $send2(self, $find_super(self, 'instance_of?', self['$instance_of?'], false, true), 'instance_of?', [klass], nil);
    }
  end

  def lcm(other)
    unless ::Integer === other
      ::Kernel.raise ::TypeError, 'not an integer'
    end

    %x{
      if (self == 0 || other == 0) {
        return 0;
      }
      else {
        return Math.abs(self * other / #{gcd(other)});
      }
    }
  end

  def next
    `self + 1`
  end

  def nobits?(mask)
    mask = `$coerce_to_or_raise(mask, Opal.Integer, "to_int")`
    (self & mask) == 0
  end

  def nonzero?
    `self == 0 ? nil : self`
  end

  def numerator
    if nan? || infinite?
      self
    else
      super
    end
  end

  def odd?
    `self % 2 !== 0`
  end

  def ord
    self
  end

  def pow(b, m = undefined)
    %x{
      if (m === undefined) {
        if (self == 0 && #{b} < 0) {
          #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'}
        }
        return #{self**b}
      }

      // The integer checks follow CRuby int_pow: a non-Integer FIRST
      // argument is refused before anything else, a negative one with a
      // modulus is the RangeError, and the modulus check names "all
      // arguments". Whole-valued Floats cannot be told from Integers here
      // (the 5.0/12.0 pins sit in the whole-valued filter family).
      if (!#{::Integer === b}) {
        #{::Kernel.raise ::TypeError, 'Integer#pow() 2nd argument not allowed unless a 1st argument is integer'}
      }

      if (b < 0) {
        #{::Kernel.raise ::RangeError, 'Integer#pow() 1st argument cannot be negative when 2nd argument specified'}
      }

      if (!#{::Integer === m}) {
        #{::Kernel.raise ::TypeError, 'Integer#pow() 2nd argument not allowed unless all arguments are integers'}
      }

      if (m === 0) {
        #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'}
      }

      // Modular square-and-multiply in BigInt: the double model's (self**b)
      // % m lost every digit past 2**53 (2.pow(61, 5843009213693951)).
      var mv = Number.isInteger(m) ? BigInt(m) : BigInt(Math.trunc(m));
      var av = Number.isInteger(self) ? BigInt(self) : BigInt(Math.trunc(self));
      var mod = mv < 0n ? -mv : mv;
      var r = 1n, x = ((av % mod) + mod) % mod, n = BigInt(b);
      while (n > 0n) {
        if (n & 1n) r = (r * x) % mod;
        n >>= 1n;
        if (n > 0n) x = (x * x) % mod;
      }
      // Ruby's % signs the result by the modulus (sign like #divmod).
      if (r !== 0n && mv < 0n) r -= mod;
      return Number(r);
    }
  end

  def pred
    `self - 1`
  end

  def quo(other)
    if ::Integer === self
      # Integer#quo with a Float zero answers Infinity like any float
      # division; the ZeroDivisionError for an Integer zero is the
      # whole-valued 0.0 model gap (the pin sits in the filter).
      super
    else
      self / other
    end
  end

  def rationalize(eps = undefined)
    %x{
      if (arguments.length > 1) {
        #{::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} for 0..1)"};
      }
    }

    if ::Integer === self
      # -0.0 dispatches as an Integer here; CRuby's rationalize answers
      # the Integer 0, so the sign bit never reaches the Rational.
      ::Rational.new(`Object.is(self, -0) ? 0 : self`, 1)
    elsif infinite?
      ::Kernel.raise ::FloatDomainError, 'Infinity'
    elsif nan?
      ::Kernel.raise ::FloatDomainError, 'NaN'
    elsif `eps == null`
      # CRuby rb_flt_rationalize / nurat_rationalize_internal: the
      # simplest fraction inside the closed half-ulp window around
      # self, by continued fraction. The window bounds are exact
      # dyadic rationals, so the walk runs in BigInt (a 54-bit
      # coefficient makes double endpoints collapse, a == b); the
      # answers the specs reach always fit the 2**53 range.
      %x{
        var f = self < 0 ? -self : self,
            /* JS Math has no frexp/ldexp - the bare Math in a compiled
               module is the ::Math constant slot. Take them at Ruby
               level (corelib/math.rb), reading the body-local f through
               backticks. */
            d = #{::Math.frexp(`f`)}, fr = d[0], n = d[1] - 53,
            f53 = #{::Math.ldexp(`fr`, 53)};

        if (f53 === 0) {
          return #{::Kernel.Rational(0, 1)};
        }
        if (n >= 0) {
          /* Integer-valued: CRuby answers the exact integer, and the
             mantissa over 2**53 is the Bignum model gap - the exact
             to_r stands in. */
          return #{to_r};
        }

        var m = BigInt(f53),
            an = 2n * m - 1n, ad = 1n << BigInt(1 - n),
            bn = 2n * m + 1n, bd = ad,
            p0 = 0n, p1 = 1n, q0 = 1n, q1 = 0n, c, k, p2, q2, a2, b2;

        while (true) {
          c = (an + ad - 1n) / ad; // ceil(a)
          if (c * bd < bn) break;
          k = c - 1n;
          p2 = k * p1 + p0;
          q2 = k * q1 + q0;
          // a' = 1/(b-k), b' = 1/(a-k)
          a2 = [bd, bn - k * bd];
          b2 = [ad, an - k * ad];
          an = a2[0]; ad = a2[1];
          bn = b2[0]; bd = b2[1];
          p0 = p1; q0 = q1;
          p1 = p2; q1 = q2;
        }

        var num = c * p1 + p0, den = c * q1 + q0;
        if (den > 9007199254740991n) {
          /* a simplest fraction only reachable with Bignum parts -
             the exact dyadic to_r stands in. */
          return #{to_r};
        }
        num = Number(num);
        if (self < 0) num = -num;
        return #{::Kernel.Rational(`num`, `Number(den)`)};
      }
    else
      to_r.rationalize(eps)
    end
  end

  def remainder(y)
    # CRuby checks the zero divisor first (rb_num_mod): ZeroDivisionError
    # even for 0.0, before any division happens. The residue is the
    # TRUNCATING division's (sign of self), while Number#/ floors:
    # -7.remainder(2) is -1, not the floor answer 1.
    if `y.$$is_number && y === 0`
      ::Kernel.raise ::ZeroDivisionError, 'divided by 0'
    end
    unless `y.$$is_number`
      return __coerced__(:remainder, y)
    end
    %x{
      var r = self - y * Math.trunc(self / y);
      return r === 0 ? 0 : r; // -0 normalizes to Integer 0
    }
  end

  def round(ndigits = undefined, half: nil)
    if ::Integer === self
      if `ndigits == null`
        return self
      end

      if ::Float === ndigits && ndigits.infinite?
        ::Kernel.raise ::RangeError, 'Infinity'
      end

      ndigits = `$coerce_to_or_raise(ndigits, Opal.Integer, "to_int")`

      # CRuby converts ndigits with NUM2INT: the bounds are the signed-int
      # ones, and the half: mode is validated as soon as ndigits is given
      # (42.round(1, half: :foo) is the ArgumentError even though nothing
      # needs rounding; 25.round(half: :foo) without ndigits stays 25).
      if ndigits > 2147483647
        ::Kernel.raise ::RangeError, "integer #{ndigits} too big to convert to 'int'"
      elsif ndigits < -2147483648
        ::Kernel.raise ::RangeError, "integer #{ndigits} too small to convert to 'int'"
      end

      mode = __round_mode__(half)

      if `ndigits >= 0`
        return self
      end

      `round_decimal(self, ndigits, mode)`
    else
      if nan? && `ndigits == null`
        ::Kernel.raise ::FloatDomainError, 'NaN'
      end

      ndigits = `$coerce_to_or_raise(ndigits || 0, Opal.Integer, "to_int")`

      if ndigits <= 0
        if nan?
          ::Kernel.raise ::RangeError, 'NaN'
        elsif infinite?
          ::Kernel.raise ::FloatDomainError, 'Infinity'
        end
      elsif nan? || infinite?
        return self
      end

      mode = __round_mode__(half)

      `round_decimal(self, ndigits, mode)`
    end
  end

  # The half: mode, as the numeric code round_decimal reads. CRuby 4 knows
  # only :up (the default), :down and :even - the 3.x :half_* spellings are
  # gone. An Integer that needs no rounding never reaches this, matching
  # CRuby answering 25.round(half: :nonsense) == 25.
  def __round_mode__(half)
    return 0 if half.nil? || half == 'up'
    return 1 if half == 'down'
    return 2 if half == 'even'
    ::Kernel.raise ::ArgumentError, "invalid rounding mode: #{half}"
  end

  def times(&block)
    return enum_for(:times) { self } unless block

    %x{
      for (var i = 0; i < self; i++) {
        block(i);
      }
    }

    self
  end

  def to_f
    self
  end

  def to_i
    %x{
      if (self !== self) {
        #{::Kernel.raise ::FloatDomainError, 'NaN'};
      }
      if (!isFinite(self)) {
        #{::Kernel.raise ::FloatDomainError, 'Infinity'};
      }
    }
    `self < 0 ? Math.ceil(self) : Math.floor(self)`
  end

  def to_r
    if ::Integer === self
      ::Rational.new(self, 1)
    else
      f, e  = ::Math.frexp(self)
      f     = ::Math.ldexp(f, ::Float::MANT_DIG).to_i
      e    -= ::Float::MANT_DIG

      (f * (::Float::RADIX**e)).to_r
    end
  end

  def to_s(base = 10)
    base = `Opal.coerce_to_or_raise(#{base}, Opal.Integer, "to_int")`

    if base < 2 || base > 36
      ::Kernel.raise ::ArgumentError, "invalid radix #{base}"
    end

    # Don't lose the negative zero
    if self == 0 && `1/self === -Infinity`
      return '-0.0'
    end

    # Non-whole primitives are Floats: CRuby renders them through
    # numeric.c flo_to_s - ruby_dtoa's shortest digits (JS toString
    # produces the same digit string) placed by the decimal point:
    # fixed form when -4 < decpt < digs (or a whole mantissa with
    # decpt <= DBL_DIG, impossible for a non-whole value here), e
    # form otherwise with a ".0" mantissa tail and a signed, at
    # least two digit exponent. Whole-valued primitives stay on the
    # Integer rendering - Opal cannot tell 0.0 from 0.
    if `base === 10 && self % 1 !== 0 && isFinite(self)`
      %x{
        var s = String(self < 0 ? -self : self);
        var digits, decpt, eIdx = s.indexOf('e');
        if (eIdx >= 0) {
          digits = s.slice(0, eIdx).replace('.', '');
          decpt = 1 + parseInt(s.slice(eIdx + 1), 10);
        } else {
          var dot = s.indexOf('.');
          if (dot < 0) { digits = s; decpt = s.length; }
          else { digits = s.slice(0, dot) + s.slice(dot + 1); decpt = dot; }
        }
        var lead = 0;
        while (lead < digits.length - 1 && digits.charCodeAt(lead) === 48) lead++;
        digits = digits.slice(lead);
        decpt -= lead;
        var end = digits.length;
        while (end > 1 && digits.charCodeAt(end - 1) === 48) end--;
        digits = digits.slice(0, end);
        var digs = digits.length, str, exp;
        if (decpt > -4 && decpt < digs) {
          if (decpt > 0)
            str = digits.slice(0, decpt) + '.' + digits.slice(decpt);
          else
            str = '0.' + '0'.repeat(-decpt) + digits;
        } else if (decpt > 0 && decpt <= 15) {
          str = digits + '0'.repeat(decpt - digs) + '.0';
        } else {
          exp = decpt - 1;
          str = digits[0] + '.' + (digs > 1 ? digits.slice(1) : '0') +
            'e' + (exp < 0 ? '-' : '+') + String(exp < 0 ? -exp : exp).padStart(2, '0');
        }
        var enc = Opal.Encoding && Opal.Encoding.US_ASCII;
        str = (self < 0 ? '-' : '') + str;
        return enc ? Opal.str(str, enc) : str;
      }
    end

    # The whole-valued tail (CRuby's Integer rendering, and any base) is
    # US-ASCII tagged too, as Integer#to_s below stamps it.
    %x{
      var ts = self.toString(base);
      var tenc = Opal.Encoding && Opal.Encoding.US_ASCII;
      return tenc ? Opal.str(ts, tenc) : ts;
    }
  end

  def truncate(ndigits = 0)
    %x{
      if (self !== self) {
        #{::Kernel.raise ::FloatDomainError, 'NaN'};
      }
      if (!isFinite(self)) {
        #{::Kernel.raise ::FloatDomainError, 'Infinity'};
      }

      var f = #{to_f};

      if (f % 1 === 0 && ndigits >= 0) {
        return f;
      }

      // CRuby flo_truncate is flo_ceil for a negative number and
      // flo_floor otherwise: toward zero. parseInt stringifies first,
      // and "-1.12e-45" reads back as -1.
      var result, roundup = f < 0 ? Math.ceil : Math.floor;
      if (ndigits >= 0) {
        var factor = Math.pow(10, ndigits);
        result = roundup(f * factor) / factor;
      } else {
        var scale = Math.pow(10, -ndigits);
        result = roundup(f / scale) * scale;
      }

      if (f % 1 === 0) {
        result = Math.round(result);
      }
      if (ndigits <= 0 && result === 0) {
        /* ndigits <= 0 answers an Integer in CRuby: no negative zero
           (Math.ceil(-1e-45) is JS -0). */
        result = 0;
      }

      return result;
    }
  end

  def digits(base = 10)
    if self < 0
      ::Kernel.raise ::Math::DomainError, 'out of domain'
    end

    base = `$coerce_to_or_raise(#{base}, Opal.Integer, "to_int")`

    if base < 2
      ::Kernel.raise ::ArgumentError, "invalid radix #{base}"
    end

    %x{
      if (self != parseInt(self)) #{::Kernel.raise ::NoMethodError, "undefined method `digits' for #{inspect}"}

      var value = self, result = [];

      if (self == 0) {
        return [0];
      }

      while (value != 0) {
        result.push(value % base);
        value = parseInt(value / base, 10);
      }

      return result;
    }
  end

  def ceildiv(other)
    if `other.$$is_number`
      if `other === 0`
        ::Kernel.raise ::ZeroDivisionError, 'divided by 0'
      end
      q = `Math.ceil(self / other)`
      return q === 0 ? 0 : q
    end
    unless other.respond_to?(:coerce, true)
      ::Kernel.raise ::TypeError, "#{other} can't be coerced into #{self.class}"
    end
    coerced = other.coerce(self)
    unless coerced.is_a?(::Array) && coerced.length == 2
      ::Kernel.raise ::TypeError, 'coerce must return [x, y]'
    end
    a, b = coerced
    # The coerced partner may be a boxed Rational, which has no #ceildiv
    # (CRuby answers ceil(x/y) for it): divide exactly and ceil.
    (a / b).ceil
  end

  def divmod(other)
    # The NaN/Infinity guards are for a numeric partner only - a
    # non-numeric partner must reach the coercion in Numeric#divmod.
    if `other.$$is_number`
      if nan? || other.nan?
        ::Kernel.raise ::FloatDomainError, 'NaN'
      elsif infinite?
        ::Kernel.raise ::FloatDomainError, 'Infinity'
      end
    end
    super
  end

  def upto(stop, &block)
    unless block_given?
      return enum_for(:upto, stop) do
        ::Kernel.raise ::ArgumentError, "comparison of #{self.class} with #{stop.class} failed" unless ::Numeric === stop
        stop < self ? 0 : stop - self + 1
      end
    end

    %x{
      if (!stop.$$is_number) {
        #{::Kernel.raise ::ArgumentError, "comparison of #{self.class} with #{stop.class} failed"}
      }
      for (var i = self; i <= stop; i++) {
        block(i);
      }
    }

    self
  end

  def zero?
    `self == 0`
  end

  # Since bitwise operations are 32 bit, declare it to be so.
  def size
    # CRuby: a Fixnum is the machine long (8 bytes on this LP64 model); a
    # Bignum reports ceil(bit_length / 8) - the 4.0.9 ladder: 2**63 -> 8,
    # 2**64 -> 9, 2**100 -> 13. Exact integer doubles get the exact bit
    # length through BigInt; literals that rounded at parse time report the
    # stored value (the 2**64-1 line sits in the precision filter family).
    if `Number.isSafeInteger(self)`
      return 8
    end
    if `Number.isInteger(self)`
      bits = `(() => { var b = self < 0 ? -BigInt(self) : BigInt(self); return b.toString(2).length })()`
      return (bits + 7) / 8
    end
    8
  end

  def nan?
    `isNaN(self)`
  end

  def finite?
    `self != Infinity && self != -Infinity && !isNaN(self)`
  end

  def infinite?
    %x{
      if (self == Infinity) {
        return +1;
      }
      else if (self == -Infinity) {
        return -1;
      }
      else {
        return nil;
      }
    }
  end

  def positive?
    `self != 0 && (self == Infinity || 1 / self > 0)`
  end

  def negative?
    # CRuby flo_negative_p is value < 0.0: -0.0 answers false (the
    # 1/self form catches the negative-zero sign bit CRuby ignores).
    `self < 0`
  end

  %x{
    function numberToUint8Array(num) {
      var uint8array = new Uint8Array(8);
      new DataView(uint8array.buffer).setFloat64(0, num, true);
      return uint8array;
    }

    function uint8ArrayToNumber(arr) {
      return new DataView(arr.buffer).getFloat64(0, true);
    }

    function incrementNumberBit(num) {
      var arr = numberToUint8Array(num);
      for (var i = 0; i < arr.length; i++) {
        if (arr[i] === 0xff) {
          arr[i] = 0;
        } else {
          arr[i]++;
          break;
        }
      }
      return uint8ArrayToNumber(arr);
    }

    function decrementNumberBit(num) {
      var arr = numberToUint8Array(num);
      for (var i = 0; i < arr.length; i++) {
        if (arr[i] === 0) {
          arr[i] = 0xff;
        } else {
          arr[i]--;
          break;
        }
      }
      return uint8ArrayToNumber(arr);
    }
  }

  def next_float
    return ::Float::INFINITY if self == ::Float::INFINITY
    return ::Float::NAN if nan?

    if self >= 0
      # Math.abs() is needed to handle -0.0
      `incrementNumberBit(Math.abs(self))`
    else
      `decrementNumberBit(self)`
    end
  end

  def prev_float
    return -::Float::INFINITY if self == -::Float::INFINITY
    return ::Float::NAN if nan?

    if self > 0
      `decrementNumberBit(self)`
    else
      `-incrementNumberBit(Math.abs(self))`
    end
  end

  alias arg angle
  alias eql? ==
  alias inspect to_s
  alias kind_of? is_a?
  alias magnitude abs
  alias modulo %
  alias object_id __id__
  alias phase angle
  alias succ next
  alias to_int to_i
end

::Fixnum = ::Number

class ::Integer < ::Numeric
  `self.$$is_number_class = true`
  `self.$$is_integer_class = true`

  class << self
    def allocate
      ::Kernel.raise ::TypeError, "allocator undefined for #{name}"
    end

    undef :new

    def sqrt(n)
      unless `n.$$is_number`
        n = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
      end
      %x{
        if (n !== n) {
          #{::Kernel.raise ::FloatDomainError, 'NaN'}
        }
        if (n === Infinity || n === -Infinity) {
          #{::Kernel.raise ::FloatDomainError, 'Infinity'}
        }
        if (n < 0) {
          #{::Kernel.raise ::Math::DomainError, 'Numerical argument is out of domain - "isqrt"'}
        }

        // isqrt over the stored value: Math.sqrt seeds the answer and the
        // BigInt fixups make it exact (parseInt(Math.sqrt(2**100)) alone
        // was only as good as the double sqrt).
        if (!Number.isInteger(n)) n = Math.floor(n);
        var bv = BigInt(n);
        var r = BigInt(Math.floor(Math.sqrt(n)));
        while ((r + 1n) * (r + 1n) <= bv) r += 1n;
        while (r * r > bv) r -= 1n;
        return Number(r);
      }
    end

    def try_convert(object)
      `Opal.coerce_to_or_nil(object, self, "to_int")`
    end
  end

  # CRuby owns these on Integer itself, and the UnboundMethod walk starts
  # there: the bridged Number.prototype table is NOT on the JS prototype
  # chain of Integer.$$prototype, so defs and aliases living on ::Number
  # answer "MISS" (or the Comparable/Kernel fallback) to that walk even
  # though runtime dispatch reaches them through the effective_proto
  # redirect. The alias pins (=== is an alias of ==, inspect of to_s, next
  # of succ) and "Integer#zero? overrides Numeric#zero?" need the entries
  # on Integer itself - mirror the bodies here.
  def ==(other)
    %x{
      if (other.$$is_number) {
        return self.valueOf() === other.valueOf();
      }
      else if (#{other.respond_to? :==}) {
        return #{other == self} ? true : false;
      }
      else {
        return false;
      }
    }
  end

  alias === ==

  def to_s(base = 10)
    base = `$coerce_to_or_raise(base, Opal.Integer, "to_int")`

    if base < 2 || base > 36
      ::Kernel.raise ::ArgumentError, "invalid radix #{base}"
    end

    # CRuby tags every Integer#to_s answer US-ASCII (any base): the
    # digits never carry the process locale's encoding. Same tagging as
    # Float#to_s above.
    %x{
      var s = self.toString(base);
      var enc = Opal.Encoding && Opal.Encoding.US_ASCII;
      return enc ? Opal.str(s, enc) : s;
    }
  end

  alias inspect to_s

  def zero?
    `self === 0`
  end

  def next
    `self + 1`
  end

  alias succ next

  self::MAX = `Math.pow(2, 30) - 1`
  self::MIN = `-Math.pow(2, 30)`
end

class ::Float < ::Numeric
  `self.$$is_number_class = true`

  class << self
    def allocate
      ::Kernel.raise ::TypeError, "allocator undefined for #{name}"
    end

    undef :new

    def ===(other)
      `!!other.$$is_number`
    end
  end

  self::INFINITY = `Infinity`
  self::MAX      = `Number.MAX_VALUE`
  # CRuby's MIN is DBL_MIN, the smallest NORMAL number - not the
  # smallest subnormal (JS's Number.MIN_VALUE, 5e-324).
  self::MIN      = `2.2250738585072014e-308`
  self::NAN      = `NaN`

  self::DIG      = 15
  self::MANT_DIG = 53
  self::RADIX    = 2

  self::EPSILON = `Number.EPSILON || 2.2204460492503130808472633361816E-16`

  # CRuby's Init_float defines each of these pairs from ONE C function, so
  # the UnboundMethod alias pins hold: real aliases (wrappers sharing the
  # source body through $$alias_of), not lookalike defs. to_i has no slot
  # reachable from Float's prototype chain (it lives on the bridged native
  # Number prototype), so Float carries it and aliases to_int to it.
  alias === ==
  alias inspect to_s
  alias quo fdiv
  def to_i
    %x{
      if (self !== self) {
        #{::Kernel.raise ::FloatDomainError, 'NaN'};
      }
      if (!isFinite(self)) {
        #{::Kernel.raise ::FloatDomainError, 'Infinity'};
      }
    }
    `self < 0 ? Math.ceil(self) : Math.floor(self)`
  end
  alias to_int to_i
end
