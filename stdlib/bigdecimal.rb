# backtick_javascript: true

class BigDecimal < Numeric; end

require 'opal/raw'
require 'bigdecimal/bignumber'

module Kernel
  def BigDecimal(initial, digits = 0)
    bigdecimal = BigDecimal.allocate
    bigdecimal.initialize(initial, digits)
    bigdecimal
  end
end

class BigDecimal < Numeric
  VERSION = '0'

  ROUND_MODE = 256

  # NOTE: the numeric values of the ROUND_* constants
  # follow BigNumber.js, they are NOT the same as MRI
  ROUND_UP = 0
  ROUND_DOWN = 1
  ROUND_CEILING = 2
  ROUND_FLOOR = 3
  ROUND_HALF_UP = 4
  ROUND_HALF_DOWN = 5
  ROUND_HALF_EVEN = 6

  SIGN_NaN = 0
  SIGN_POSITIVE_ZERO = 1
  SIGN_NEGATIVE_ZERO = -1
  SIGN_POSITIVE_FINITE = 2
  SIGN_NEGATIVE_FINITE = -2
  SIGN_POSITIVE_INFINITE = 3
  SIGN_NEGATIVE_INFINITE = -3

  def self.limit(digits = nil)
    @digits = digits if digits
    @digits
  end

  def self.mode(mode, value = nil)
    case mode
    when ROUND_MODE
      @round_mode = value if value
      @round_mode || ROUND_HALF_UP
    end
  end

  attr_reader :bignumber

  def initialize(initial, digits = 0)
    @bignumber = `
      (function () {
        var BN = #{BigNumber}, v = initial;
        if (typeof v === 'number') {
          // bignumber.js 2.x refuses JS numbers over 15 significant digits;
          // String() carries them in a form BigNumber accepts ("1e+21"), and
          // keeps the sign of a negative zero.
          v = new BN(Object.is(v, -0) ? '-0' : String(v));
        } else if (Opal.is_a(v, #{::Rational})) {
          // exact fraction at the current DECIMAL_PLACES working precision
          v = new BN(String(v['$numerator']())).div(new BN(String(v['$denominator']())))
        } else if (!(v instanceof BN)) {
          v = new BN(v);
        }
        return v;
      })()
    `
  end

  def ==(other)
    case other
    when self.class
      bignumber.JS.equals(other.bignumber)
    when Number
      converted = BigDecimal.bigdecimal_of(other)
      bignumber.JS.equals(converted)
    else
      false
    end
  end

  def <=>(other)
    converted = case other
                when self.class
                  other.bignumber
                when Number
                  BigDecimal.bigdecimal_of(other)
                end
    result = converted && bignumber.JS.comparedTo(converted)
    `#{result} === null ? nil : #{result}`
  end

  # CRuby compares a Float receiver through at most 16 significant decimal
  # digits: the shortest round-trip decimal (JS String's), TRUNCATED (not
  # rounded) at 16 significant digits. Integers stay exact.
  def self.bigdecimal_of(value)
    `
      var BN = #{BigNumber}, b = new BN(String(#{value}));
      if (b.c) b = b.round(15 - b.e, BN.ROUND_DOWN);
      return b;
    `
  end

  def <(other)
    return false if nan? || other && other.nan?
    super
  end

  def <=(other)
    return false if nan? || other && other.nan?
    super
  end

  def >(other)
    return false if nan? || other && other.nan?
    super
  end

  def >=(other)
    return false if nan? || other && other.nan?
    super
  end

  def abs
    BigDecimal(bignumber.JS.abs)
  end

  def add(other, digits = 0)
    if digits.nil?
      raise TypeError, 'wrong argument type nil (expected Fixnum)'
    end

    if digits < 0
      raise ArgumentError, 'argument must be positive'
    end

    other, _ = coerce(other)

    result = bignumber.JS.plus(other.bignumber)

    if digits > 0
      result = result.JS.toDigits(digits, self.class.mode(ROUND_MODE))
    end

    BigDecimal(result)
  end

  def ceil(n = nil)
    unless bignumber.JS.isFinite
      raise FloatDomainError, "Computation results to 'Infinity'"
    end

    if n.nil?
      bignumber.JS.round(0, ROUND_CEILING).JS.toNumber
    elsif n >= 0
      BigDecimal(bignumber.JS.round(n, ROUND_CEILING))
    else
      BigDecimal(bignumber.JS.round(0, ROUND_CEILING))
    end
  end

  def coerce(other)
    case other
    when self.class
      [other, self]
    when Number
      [BigDecimal(other), self]
    else
      raise TypeError, "#{other.class} can't be coerced into #{self.class}"
    end
  end

  def div(other, digits = nil)
    return self / other if digits == 0

    other, _ = coerce(other)

    if nan? || other.nan?
      raise FloatDomainError, "Computation results to 'NaN'(Not a Number)"
    end

    if digits.nil?
      if other.zero?
        raise ZeroDivisionError, 'divided by 0'
      end

      if infinite?
        raise FloatDomainError, "Computation results to 'Infinity'"
      end

      return BigDecimal(bignumber.JS.dividedToIntegerBy(other.bignumber))
    end

    BigDecimal(bignumber.JS.dividedBy(other.bignumber).JS.round(digits, self.class.mode(ROUND_MODE)))
  end

  def finite?
    bignumber.JS.isFinite
  end

  def infinite?
    return nil if finite? || nan?
    bignumber.JS.isNegative ? -1 : 1
  end

  def minus(other)
    other, _ = coerce(other)
    BigDecimal(bignumber.JS.minus(other.bignumber))
  end

  def mult(other, digits = nil)
    other, _ = coerce(other)

    if digits.nil?
      return BigDecimal(bignumber.JS.times(other.bignumber))
    end

    BigDecimal(bignumber.JS.times(other.bignumber).JS.round(digits, self.class.mode(ROUND_MODE)))
  end

  def nan?
    bignumber.JS.isNaN
  end

  def quo(other)
    other, _ = coerce(other)
    BigDecimal(bignumber.JS.dividedBy(other.bignumber))
  end

  def sign
    if bignumber.JS.isNaN
      return SIGN_NaN
    end
    if bignumber.JS.isZero
      return bignumber.JS.isNegative ? SIGN_NEGATIVE_ZERO : SIGN_POSITIVE_ZERO
    end
    unless bignumber.JS.isFinite
      return bignumber.JS.isNegative ? SIGN_NEGATIVE_INFINITE : SIGN_POSITIVE_INFINITE
    end
    bignumber.JS.isNegative ? SIGN_NEGATIVE_FINITE : SIGN_POSITIVE_FINITE
  end

  def to_i
    unless bignumber.JS.isFinite
      raise FloatDomainError, nan? ? "Computation results in 'NaN' (Not a Number)" : "Computation results in 'Infinity'"
    end
    `Number(#{bignumber}.round(0, #{BigNumber}.ROUND_DOWN).toFixed())`
  end

  def to_r
    unless bignumber.JS.isFinite
      raise FloatDomainError, nan? ? "Computation results in 'NaN' (Not a Number)" : "Computation results in 'Infinity'"
    end
    s = `#{bignumber}.toFixed()`
    neg = s.start_with?('-')
    s = s[1..-1] if neg
    dot = s.index('.')
    int_part, frac_part = dot ? [s[0...dot], s[(dot + 1)..-1]] : [s, '']
    value = "#{int_part}#{frac_part}".to_i
    value = -value if neg
    Rational(value, 10**frac_part.size)
  end

  # CRuby's [precision, scale]: precision counts every decimal digit the
  # value carries (leading zeros of a fraction included, trailing fractional
  # zeros dropped); scale is the last significant digit's decimal position.
  # Non-finite values answer [0, 0].
  def precision_scale
    return [0, 0] unless bignumber.JS.isFinite
    return [0, 0] if bignumber.JS.isZero
    _neg, e, digits = fixed_parts
    sd = digits.size
    if e >= 0
      [[e + 1, sd].max, [sd - e - 1, 0].max]
    else
      [sd - e - 1, sd - e - 1]
    end
  end

  # Shared digit model: bignumber.js stores its coefficient in base-1e14
  # chunks, so read the rendered plain decimal instead. Answers
  # [negative?, exponent of the first significant digit (bn.e), significant
  # digits string — sd() digits, no leading placeholders, no artificial
  # trailing zeros].
  def fixed_parts
    s = `String(#{bignumber}.toFixed())`
    neg = s.start_with?('-')
    s = s[1..-1] if neg
    dot = s.index('.')
    digits_all = (dot ? s[0...dot] : s) + (dot ? s[(dot + 1)..-1] : '')
    p = 0
    p += 1 while p < digits_all.size && digits_all[p] == '0'
    sd = `#{bignumber}.sd()`
    [neg, `#{bignumber}.e`, digits_all[p, sd] || '']
  end

  def sub(other, precision)
    other, _ = coerce(other)
    BigDecimal(bignumber.JS.minus(other.bignumber))
  end

  def to_f
    bignumber.JS.toNumber
  end

  # CRuby's format string: [sign flag][grouping digits][form char].
  # Forms: 'E'/'e' engineering ("0.DDDDeNN"), 'F'/'f' fixed notation
  # (always at least one fractional digit); an empty form defaults to 'E'.
  # The sign flag '+' prefixes positive values with '+', ' ' with a space;
  # grouping n inserts a space every n digits of the mantissa (0 or absent:
  # none). NaN/Infinity answer bare 'NaN'/'Infinity'.
  def to_s(format = '')
    bn = bignumber
    return 'NaN' if bn.JS.isNaN
    unless bn.JS.isFinite
      return bn.JS.isNegative ? '-Infinity' : 'Infinity'
    end

    flags = format.to_s
    sign = if flags.start_with?('+')
             '+'
           elsif flags.start_with?(' ')
             ' '
           else
             ''
           end
    grouping = `parseInt(String(#{flags}).match(/^[+ ]?([0-9]*)/)[1], 10) || 0`
    form = flags[/[A-Za-z]\z/] || 'E'

    return sign + '0.0' if bn.JS.isZero
    neg, e, digits = fixed_parts
    prefix = neg ? '-' : sign

    if form == 'F' || form == 'f'
      if e >= 0
        int_part = digits[0...(e + 1)]
        int_part += '0' * (e + 1 - digits.size) if int_part.size < e + 1
        frac_part = digits[(e + 1)..-1] || ''
      else
        int_part = '0'
        frac_part = '0' * (-e - 1) + digits
      end
      int_part = group_digits(int_part, grouping, :right)
      frac_part = group_digits(frac_part, grouping, :left)
      prefix + int_part + '.' + (frac_part.empty? ? '0' : frac_part)
    else
      prefix + '0.' + group_digits(digits, grouping, :left) + 'e' + (e + 1).to_s
    end
  end

  private

  def group_digits(value, n, side)
    return value if !n || n <= 0 || value.empty?
    parts = []
    if side == :right
      i = value.size
      while i > 0
        lo = i - n < 0 ? 0 : i - n
        parts.unshift(value[lo...i])
        i = lo
      end
    else
      i = 0
      while i < value.size
        parts << value[i...(i + n)]
        i += n
      end
    end
    parts.join(' ')
  end

  def zero?
    bignumber.JS.isZero
  end

  def power(other)
    other, _ = coerce(other)
    BigDecimal(bignumber.JS.pow(other.bignumber))
  end

  def fix
    BigDecimal(bignumber.JS.trunc)
  end

  def trunc(other = nil)
    if other.nil?
      BigDecimal(bignumber.JS.trunc)
    else
      other, _ = coerce(other)
      BigDecimal(bignumber.JS.round(other, ROUND_DOWN))
    end
  end

  alias === ==
  alias + add
  alias - minus
  alias * mult
  alias / quo
  alias ** power
  alias pow power
  alias inspect to_s
  alias truncate trunc
  alias to_int to_i
  alias eql? ==
  alias clone dup
end

# CRuby 4 removes BigDecimal.new entirely (use the Kernel#BigDecimal
# conversion instead).
class << BigDecimal
  undef_method :new
end

# CRuby's bigdecimal core extension: Integer#coerce turns both sides into
# Floats when handed a BigDecimal.
class Integer < Numeric
  def coerce(other)
    if BigDecimal === other
      [other.to_f, to_f]
    else
      super
    end
  end
end

# CRuby's BigMath (shipped with bigdecimal): log(x, precision) answers a
# BigDecimal with at least precision significant digits. bignumber.js 2.x
# carries no ln, so compute it with the atanh series after repeated
# square-root argument reduction:
# ln(x) = 2^(k+1) * atanh(z), z = (x^(1/2^k) - 1)/(x^(1/2^k) + 1).
module BigMath
  module_function

  def log(x, precision)
    `#{BigDecimal}.$log_bigmath(#{x}, #{precision})`
  end

  def exp(x, precision)
    raise NotImplementedError, 'BigMath.exp is not implemented'
  end
end

class BigDecimal
  def self.log_bigmath(x, precision)
    `
      return (function () {
        var BN = #{BigDecimal::BigNumber};
        var saved = BN.config(), dp = #{precision} + 5;
        BN.config({ DECIMAL_PLACES: dp });
        try {
          var v = x;
          if (Opal.is_a(v, #{::BigDecimal})) v = v.bignumber;
          else if (Opal.is_a(v, #{::Rational}))
            v = new BN(String(v['$numerator']())).div(new BN(String(v['$denominator']())));
          else if (!(v instanceof BN)) v = new BN(String(v));
          if (v.lte(0) || !v.isFinite())
            #{::Kernel.raise ::Math::DomainError, 'non-positive x'};

          // argument reduction: k square roots until y is near 1
          var y = v, k = 0;
          while (y.gt(1.2) || y.lt(0.8)) { y = y.sqrt(); k++; }

          var z = y.minus(1).div(y.plus(1));
          var z2 = z.times(z);
          var term = z, sum = z, n = 1, addend;
          var eps = new BN('1e-' + (dp + 2));
          for (n = 1; ; n++) {
            term = term.times(z2);
            addend = term.div(2 * n + 1);
            if (addend.abs().cmp(eps) < 0) break;
            sum = sum.plus(addend);
            if (n > 100000) break;
          }
          return self['$BigDecimal'](sum.times(2).times(new BN(2).pow(k)));
        } finally { BN.config(saved); }
      })()
    `
  end
end
