# backtick_javascript: true

require 'corelib/numeric'
require 'corelib/rational/base'

class ::Rational < ::Numeric
  def self.reduce(num, den)
    num = num.to_i
    den = den.to_i

    if den == 0
      ::Kernel.raise ::ZeroDivisionError, 'divided by 0'
    elsif den < 0
      num = -num
      den = -den
    elsif den == 1
      return new(num, den)
    end

    gcd = num.gcd(den)

    new(num / gcd, den / gcd)
  end

  def self.convert(num, den)
    if num.nil? || den.nil?
      ::Kernel.raise ::TypeError, 'cannot convert nil into Rational'
    end

    if ::Integer === num && ::Integer === den
      return reduce(num, den)
    end

    if ::Float === num || ::String === num || ::Complex === num
      num = num.to_r
    end

    if ::Float === den || ::String === den || ::Complex === den
      den = den.to_r
    end

    if den.equal?(1) && !(::Integer === num)
      `Opal.coerce_to_or_raise(num, Opal.Rational, "to_r")`
    elsif ::Numeric === num && ::Numeric === den
      num / den
    else
      reduce(num, den)
    end
  end

  def initialize(num, den)
    @num = num
    @den = den
    freeze
  end

  def numerator
    @num
  end

  def denominator
    @den
  end

  def coerce(other)
    case other
    when ::Rational
      [other, self]

    when ::Integer
      [other.to_r, self]

    when ::Float
      [other, to_f]

    when ::Complex
      # CRuby keeps Complex(5) coercing to Rational (zero imaginary part);
      # a true Complex complexifies both sides.
      if other.imaginary.zero?
        [other.to_r, self]
      else
        [other, self.to_c]
      end

    else
      ::Kernel.raise ::TypeError, "#{other.class} can't be coerced into #{self.class}"
    end
  end

  def ==(other)
    case other
    when ::Rational
      @num == other.numerator && @den == other.denominator

    when ::Integer
      @num == other && @den == 1

    when ::Float
      to_f == other

    else
      other == self
    end
  end

  def <=>(other)
    case other
    when ::Rational
      @num * other.denominator - @den * other.numerator <=> 0

    when ::Integer
      @num - @den * other <=> 0

    when ::Float
      to_f <=> other

    else
      __coerced__ :<=>, other
    end
  end

  def +(other)
    case other
    when ::Rational
      num = @num * other.denominator + @den * other.numerator
      den = @den * other.denominator

      ::Kernel.Rational(num, den)

    when ::Integer
      ::Kernel.Rational(@num + other * @den, @den)

    when ::Float
      to_f + other

    else
      __coerced__ :+, other
    end
  end

  def -(other)
    case other
    when ::Rational
      num = @num * other.denominator - @den * other.numerator
      den = @den * other.denominator

      ::Kernel.Rational(num, den)

    when ::Integer
      ::Kernel.Rational(@num - other * @den, @den)

    when ::Float
      to_f - other

    else
      __coerced__ :-, other
    end
  end

  def *(other)
    case other
    when ::Rational
      num = @num * other.numerator
      den = @den * other.denominator

      ::Kernel.Rational(num, den)

    when ::Integer
      # The multiply overflows the JS double once a factor passes
      # 2**53 (a CRuby Bignum): fall back to the Float answer CRuby's
      # rb_mul returns then, or the Infinity ratio would recurse through
      # Kernel.Rational's reduction forever.
      if `!isFinite(#{@num} * other)`
        to_f * other
      else
        ::Kernel.Rational(@num * other, @den)
      end

    when ::Float
      to_f * other

    else
      __coerced__ :*, other
    end
  end

  def /(other)
    case other
    when ::Rational
      num = @num * other.denominator
      den = @den * other.numerator

      ::Kernel.Rational(num, den)

    when ::Integer
      if other == 0
        to_f / 0.0
      else
        ::Kernel.Rational(@num, @den * other)
      end

    when ::Float
      to_f / other

    else
      __coerced__ :/, other
    end
  end

  def **(other)
    case other
    when ::Integer
      if self == 0 && other < 0
        # CRuby raises ZeroDivisionError for an Integer exponent here, but
        # it tells -1 from -1.0 and Opal cannot (-1.0 IS -1, an
        # integer-valued Double dispatches as Integer): the same shape has
        # to answer Infinity for the Rational(0) ** -1.0 pin, so CRuby's
        # ZeroDivisionError answers stay in the float filter family.
        ::Float::INFINITY
      elsif (other >= 9223372036854775808 || other <= -9223372036854775808) && self != 0 && self != 1 && self != -1
        # an exponent outside the Fixnum range (a CRuby "Bignum"): CRuby
        # raises unless the base is 0 or ±1. Without this gate the
        # arithmetic below descends into @num**other's Float conversion
        # and recursed to a stack overflow. The -1 base's parity answer
        # stays wrong for bignum_value(1) - 2**63+1 rounds to the even
        # double 2**63 in the JS-number model (that name sits in the
        # Bignum filter family).
        ::Kernel.raise ::ArgumentError, 'exponent is too large'
      elsif other > 0
        ::Kernel.Rational(@num**other, @den**other)
      elsif other < 0
        ::Kernel.Rational(@den**-other, @num**-other)
      else
        ::Kernel.Rational(1, 1)
      end

    when ::Float
      to_f**other

    when ::Rational
      if other == 0
        ::Kernel.Rational(1, 1)
      elsif other.denominator == 1
        if other < 0
          ::Kernel.Rational(@den**other.numerator.abs, @num**other.numerator.abs)
        else
          ::Kernel.Rational(@num**other.numerator, @den**other.numerator)
        end
      elsif self == 0 && other < 0
        ::Kernel.raise ::ZeroDivisionError, 'divided by 0'
      else
        # A fractional exponent answers a Float in CRuby. Going through
        # to_f**other would send the Rational back into this method
        # (Float#** coerces it right back here) - the exponent must be a
        # Float for the arithmetic to end there.
        to_f**other.to_f
      end

    else
      __coerced__ :**, other
    end
  end

  def abs
    ::Kernel.Rational(@num.abs, @den.abs)
  end

  # CRuby's Rational#magnitude is an alias of the Rational#abs above, not the
  # Numeric one (Numeric's alias would bind the wrong body here).
  alias magnitude abs

  def ceil(precision = 0)
    if precision == 0
      (-(-@num / @den)).ceil
    else
      with_precision(:ceil, precision)
    end
  end

  def floor(precision = 0)
    if precision == 0
      (-(-@num / @den)).floor
    else
      with_precision(:floor, precision)
    end
  end

  def hash
    [::Rational, @num, @den].hash
  end

  def inspect
    "(#{self})"
  end

  def rationalize(eps = undefined)
    %x{
      if (arguments.length > 1) {
        #{::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} for 0..1)"};
      }

      if (eps == null) {
        return self;
      }

      var e = #{eps.abs},
          a = #{self - `e`},
          b = #{self + `e`};

      var p0 = 0,
          p1 = 1,
          q0 = 1,
          q1 = 0,
          p2, q2;

      var c, k, t;

      while (true) {
        c = #{`a`.ceil};

        /* CRuby nurat_rationalize_internal breaks on f_lt_p(c, b): when
           ceil(a) == b the closed interval's integer endpoint is NOT the
           answer it picks - the recursion continues and a simpler pair
           falls out of the final c * p1 + p0. */
        if (#{`c` < `b`}) {
          break;
        }

        k  = c - 1;
        p2 = k * p1 + p0;
        q2 = k * q1 + q0;
        t  = #{1 / (`b` - `k`)};
        b  = #{1 / (`a` - `k`)};
        a  = t;

        p0 = p1;
        q0 = q1;
        p1 = p2;
        q1 = q2;
      }

      return #{::Kernel.Rational(`c * p1 + p0`, `c * q1 + q0`)};
    }
  end

  def round(precision = 0)
    return with_precision(:round, precision) unless precision == 0
    return 0 if @num == 0
    return @num if @den == 1

    num = @num.abs * 2 + @den
    den = @den * 2

    approx = (num / den).truncate

    if @num < 0
      -approx
    else
      approx
    end
  end

  def to_f
    # fdiv, not /: Number#/ is floor division, which answered 0 for
    # Rational(1, 4).to_f.
    @num.fdiv(@den)
  end

  def to_i
    truncate
  end

  def to_r
    self
  end

  def to_s
    "#{@num}/#{@den}"
  end

  def truncate(precision = 0)
    if precision == 0
      @num < 0 ? ceil : floor
    else
      with_precision(:truncate, precision)
    end
  end

  def with_precision(method, precision)
    ::Kernel.raise ::TypeError, 'not an Integer' unless ::Integer === precision

    p = 10**precision
    s = self * p

    if precision < 1
      (s.send(method) / p).to_i
    else
      ::Kernel.Rational(s.send(method), p)
    end
  end

  # String#to_r's conversion: Opal.kernel_to_r parses the exact-decimal
  # number prefix as CRuby's String#to_r does (a binary Float round-trip
  # here answers 3.33 as 1874623344892969/562949953421312, not 333/100).
  def self.from_string(string)
    %x{
      var value = Opal.kernel_to_r(string);

      if (value !== null && value.$$kernel_zde)
        #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'}; // "1/0".to_r raises, as CRuby's

      if (value === null) return #{::Kernel.Rational(0, 1)};
      if (typeof value === 'number') return #{::Kernel.Rational(`value`)};
      return value;
    }
  end

  alias divide /
  alias quo /

  # the marshaling seam CRuby 4.0 has: Rational dumps as U: with a
  # [numerator, denominator] payload
  def marshal_dump
    [numerator, denominator]
  end

  def marshal_load(payload)
    initialize(payload[0], payload[1])
  end

  # CRuby's copy_over_check seam: Rational's marshal protocol methods are
  # private on the class (Marshal reaches them through its own send)
  private :marshal_dump, :marshal_load
end
