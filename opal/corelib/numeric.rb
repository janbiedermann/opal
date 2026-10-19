# backtick_javascript: true
# use_strict: true

require 'corelib/comparable'

class ::Numeric
  include ::Comparable

  def coerce(other)
    if other.instance_of? self.class
      return [other, self]
    end

    [::Kernel.Float(other), ::Kernel.Float(self)]
  end

  def __coerced__(method, other)
    if other.respond_to?(:coerce, true)
      # CRuby rb_num_coerce_bin insists on a 2-element Array - a coerce
      # answer of anything else is the TypeError, not a downstream error.
      coerced = other.coerce(self)
      unless coerced.is_a?(::Array) && coerced.length == 2
        # CRuby do_coerce(err): the comparison family (rb_num_coerce_cmp/
        # relop, err=0) aborts to nil on a NIL answer from #coerce, but
        # ANY other misshapen answer raises the TypeError for both
        # protocols ("coerce must return [x, y]" is unconditional).
        if coerced.nil? && (method == :<=> || method == :< || method == :<= || method == :> || method == :>=)
          return nil
        end
        ::Kernel.raise ::TypeError, 'coerce must return [x, y]'
      end
      a, b = coerced
      a.__send__ method, b
    else
      case method
      when :+, :-, :*, :/, :%, :&, :|, :^, :**
        ::Kernel.raise ::TypeError, "#{other.class} can't be coerced into Numeric"
      when :remainder
        ::Kernel.raise ::TypeError, "#{other.class} can't be coerced into #{self.class}"
      when :>, :>=, :<, :<=, :<=>
        ::Kernel.raise ::ArgumentError, "comparison of #{self.class} with #{other.class} failed"
      end
    end
  end

  def <=>(other)
    if equal? other
      return 0
    end

    nil
  end

  def +@
    self
  end

  def -@
    0 - self
  end

  def %(other)
    self - other * div(other)
  end

  # CRuby's Numeric#remainder (num_remainder): a non-Numeric other goes
  # through the coerce protocol once (rb_num_coerce_bin's do_coerce), then
  # % answers; when z is non-zero and x and y carry opposite signs the
  # answer is z - y (an infinite Float y answers x). The sign probes are
  # real message sends (the spec's mocks pin the send order).
  def remainder(other)
    x = self
    y = other
    unless y.is_a?(::Numeric)
      unless y.respond_to?(:coerce, true)
        ::Kernel.raise ::TypeError, "#{y.class} can't be coerced into #{x.class}"
      end
      x, y = y.coerce(x)
    end
    z = x % y
    return z if z == 0
    if (x < 0 && y > 0) || (x > 0 && y < 0)
      return x if `y === Infinity || y === -Infinity`
      return z - y
    end
    z
  end

  def abs
    self < 0 ? -self : self
  end

  def abs2
    self * self
  end

  def angle
    self < 0 ? ::Math::PI : 0
  end

  def ceil(ndigits = 0)
    to_f.ceil(ndigits)
  end

  def conj
    self
  end

  def denominator
    to_r.denominator
  end

  def div(other)
    # CRuby's num_div: rb_equal(0, y) raises BEFORE anything divides
    # (a whole-valued 0.0 counts - the model gap the ZeroDivisionError
    # pins accept), then (self / other).floor answers. A Complex zero is
    # caught by the same == probe, so no coercion is ever attempted for
    # a Numeric argument.
    if other == 0
      ::Kernel.raise ::ZeroDivisionError, 'divided by 0'
    end

    unless other.is_a?(::Numeric)
      # Integer#div (fix_divide with op "div") falls through to
      # rb_num_coerce_bin: the coerce pair's left side receives #div
      # (the mspec pin y.coerce -> [x, y]; x.div(y)).
      unless other.respond_to?(:coerce, true)
        ::Kernel.raise ::TypeError, "#{other.class} can't be coerced into #{self.class}"
      end
      coerced = other.coerce(self)
      unless coerced.is_a?(::Array) && coerced.length == 2
        ::Kernel.raise ::TypeError, 'coerce must return [x, y]'
      end
      a, b = coerced
      return a.div(b)
    end

    (self / other).floor
  end

  def divmod(other)
    [div(other), self % other]
  end

  def fdiv(other)
    # Float division without the Integer floor gate - and division by zero
    # answers Infinity (CRuby fdiv never takes the Integer raise path).
    # A boxed self goes through to_f first (the spec's mock pins it).
    if `typeof self === 'number' && typeof other === 'number'`
      return `self / other`
    end
    to_f / other
  end

  def floor(ndigits = 0)
    to_f.floor(ndigits)
  end

  def i
    ::Kernel.Complex(0, self)
  end

  def imag
    0
  end

  def integer?
    false
  end

  def nonzero?
    zero? ? nil : self
  end

  def numerator
    to_r.numerator
  end

  def polar
    [abs, arg]
  end

  def quo(other)
    `Opal.coerce_to_or_raise(self, #{::Rational}, "to_r")` / other
  end

  def real
    self
  end

  def real?
    true
  end

  def rect
    [self, 0]
  end

  def round(digits = undefined)
    to_f.round(digits)
  end

  def step(limit = undefined, step = undefined, to: undefined, by: undefined, &block)
    %x{
      if (limit !== undefined && to !== undefined) {
        #{::Kernel.raise ::ArgumentError, 'to is given twice'}
      }

      if (step !== undefined && by !== undefined) {
        #{::Kernel.raise ::ArgumentError, 'step is given twice'}
      }

      if (to !== undefined) {
        limit = to;
      }

      if (by !== undefined) {
        step = by;
      }

      if (limit === undefined) {
        limit = nil;
      }

      function validateParameters() {
        if (step === nil) {
          #{::Kernel.raise ::TypeError, 'step must be numeric'}
        }

        if (step != null && #{step == 0}) {
          #{::Kernel.raise ::ArgumentError, "step can't be 0"}
        }

        if (step === nil || step == null) {
          step = 1;
        }

        var sign = #{step <=> 0};

        if (sign === nil) {
          #{::Kernel.raise ::ArgumentError, "0 can't be coerced into #{step.class}"}
        }

        if (limit === nil || limit == null) {
          limit = sign > 0 ? #{::Float::INFINITY} : #{-::Float::INFINITY};
        }

        #{::Opal.compare(self, limit)}
      }

      function stepFloatSize() {
        if ((step > 0 && self > limit) || (step < 0 && self < limit)) {
          return 0;
        } else if (step === Infinity || step === -Infinity) {
          return 1;
        } else {
          var abs = Math.abs, floor = Math.floor,
              err = (abs(self) + abs(limit) + abs(limit - self)) / abs(step) * #{::Float::EPSILON};

          if (err === Infinity || err === -Infinity) {
            return 0;
          } else {
            if (err > 0.5) {
              err = 0.5;
            }

            return floor((limit - self) / step + err) + 1
          }
        }
      }

      function stepSize() {
        validateParameters();

        if (step === 0) {
          return Infinity;
        }

        if (step % 1 !== 0) {
          return stepFloatSize();
        } else if ((step > 0 && self > limit) || (step < 0 && self < limit)) {
          return 0;
        } else {
          var ceil = Math.ceil, abs = Math.abs,
              lhs = abs(self - limit) + 1,
              rhs = abs(step);

          return ceil(lhs / rhs);
        }
      }

    }

    unless block_given?
      if (!limit || limit.is_a?(::Numeric)) &&
         (!step || step.is_a?(::Numeric))

        return ::Enumerator::ArithmeticSequence.new(
          [limit, step, ('to: ' if to), ('by: ' if by)], self
        )
      else
        return enum_for(:step, limit, step, &`stepSize`)
      end
    end

    %x{
      validateParameters();

      var isDesc = #{step.negative?},
          isInf = #{step == 0} ||
                  (limit === Infinity && !isDesc) ||
                  (limit === -Infinity && isDesc);

      if (self.$$is_number && step.$$is_number && limit.$$is_number) {
        if (self % 1 === 0 && (isInf || limit % 1 === 0) && step % 1 === 0) {
          var value = self;

          if (isInf) {
            for (;; value += step) {
              block(value);
            }
          } else if (isDesc) {
            for (; value >= limit; value += step) {
              block(value);
            }
          } else {
            for (; value <= limit; value += step) {
              block(value);
            }
          }

          return self;
        } else {
          var begin = #{to_f}.valueOf();
          step = #{step.to_f}.valueOf();
          limit = #{limit.to_f}.valueOf();

          var n = stepFloatSize();

          if (!isFinite(step)) {
            if (n !== 0) block(begin);
          } else if (step === 0) {
            while (true) {
              block(begin);
            }
          } else {
            for (var i = 0; i < n; i++) {
              var d = i * step + self;
              if (step >= 0 ? limit < d : limit > d) {
                d = limit;
              }
              block(d);
            }
          }

          return self;
        }
      }
    }

    counter = self

    while `isDesc ? #{counter >= limit} : #{counter <= limit}`
      yield counter
      counter += step
    end
  end

  def to_c
    ::Kernel.Complex(self, 0)
  end

  def to_int
    to_i
  end

  def truncate(ndigits = 0)
    to_f.truncate(ndigits)
  end

  def zero?
    self == 0
  end

  def positive?
    self > 0
  end

  def negative?
    self < 0
  end

  def dup
    self
  end

  def clone(freeze: true)
    self
  end

  def finite?
    true
  end

  def infinite?
    return -1 if `Number.NEGATIVE_INFINITY == self`
    return 1 if `Number.POSITIVE_INFINITY == self`
    nil
  end

  alias arg angle
  alias conjugate conj
  alias imaginary imag
  alias magnitude abs
  alias modulo %
  alias phase arg
  alias rectangular rect
end

%x{
  // Strict numeric string parsers for Kernel#Complex and Kernel#Rational,
  // mirroring CRuby's parse_numeric as the kernels apply it: an optional
  // blank around a core that itself holds no blanks (CRuby rejects
  // "1 + 2i", "3 / 4", "0b11"), decimal-only digits with single internal
  // underscores, an optional attached n/d fraction whose denominator
  // carries no sign, the i/I/j/J imaginary unit and the m@a polar form.
  // A failed parse answers nil; the ZeroDivisionError of "1/0" is raised
  // while building the value, as in CRuby.
  var kernel_number_ws = /[ \t\n\v\f\r]/;

  function kernel_number_parser(str, lenient) {
    // boxed strings are new String(...) wrappers, so content is read with
    // valueOf; String(...) covers both shapes
    var s = typeof str === 'string' ? str : str.valueOf(),
        n = s.length;
    var p = 0;

    function skip_ws() {
      while (p < n && kernel_number_ws.test(s.charAt(p))) p++;
    }

    // digits with single internal underscores: "1_2" ok, "_1", "1_", "1__2" not;
    // a lenient (String#to_r style) parse stops at the bad underscore and
    // keeps the digits it already has, as CRuby's String#to_r does
    function digits() {
      var out = '', start = p, last_us = true;
      while (p < n) {
        var c = s.charAt(p);
        if (c === '_') {
          if (last_us) {
            if (lenient && out !== '') return out;
            p = start;
            return null;
          }
          last_us = true; p++; continue;
        }
        if (c >= '0' && c <= '9') { out += c; last_us = false; p++; continue; }
        break;
      }
      if (out === '' || last_us) {
        if (lenient && out !== '') return out;
        p = start;
        return null;
      }
      return out;
    }

    // [+|-] digits [. digits] [eE [+-] digits], an attached /n/d fraction;
    // exact decimals answer Rational values when rational_exact is set
    // (Kernel#Rational needs 0.52 as 13/25), Floats otherwise.
    function number(rational_exact, allow_slash, allow_sign) {
      var start = p, sign = 1;
      if (allow_sign) {
        if (s.charAt(p) === '+') p++;
        else if (s.charAt(p) === '-') { sign = -1; p++; }
      }
      var ip = digits(), fp = null, exp = null;
      if (s.charAt(p) === '.' && s.charAt(p + 1) >= '0' && s.charAt(p + 1) <= '9') {
        p++;
        fp = digits();
        if (fp === null) { p = start; return null; }
      }
      if (ip === null && fp === null) { p = start; return null; } // a bare sign or ".x"
      if (s.charAt(p) === 'e' || s.charAt(p) === 'E') {
        var se = p;
        p++;
        var esign = 1;
        if (s.charAt(p) === '+') p++;
        else if (s.charAt(p) === '-') { esign = -1; p++; }
        var ed = digits();
        if (ed === null) p = se;
        else exp = esign * parseInt(ed, 10);
      }
      var value;
      if (rational_exact && (fp !== null || exp !== null)) {
        var num = parseInt((ip === null ? '' : ip) + (fp === null ? '' : fp), 10) * sign,
            den = fp === null ? 1 : Math.pow(10, fp.length);
        if (exp !== null) {
          if (exp >= 0) num *= Math.pow(10, exp);
          else den *= Math.pow(10, -exp);
        }
        if (num === 0) num = 0; // JS -0 from a "-0" sign, which CRuby drops
        value = #{::Kernel.Rational(`num`, `den`)};
      } else if (fp !== null || exp !== null) {
        value = sign * parseFloat((ip === null ? '' : ip) + (fp === null ? '' : '.' + fp) + (exp === null ? '' : 'e' + exp));
      } else {
        value = sign * parseInt(ip, 10);
        if (value === 0) value = 0; // JS -0 from a "-0" sign, which CRuby drops
      }
      if (allow_slash && s.charAt(p) === '/') {
        p++;
        var den_c = number(true, false, false);
        if (den_c === null) return null;
        if (den_c !== nil && den_c.$$kernel_zde) return den_c;
        if (den_c['$=='](0)) return kernel_zero_division();
        value = #{::Kernel.Rational(`value`, `den_c`)};
      }
      return value;
    }

    return { skip_ws: skip_ws, number: number,
            char: function (back) { return s.charAt(p + (back || 0)); },
            eat: function (count) { p += count; },
            eat_ws_and_check_end: function () { skip_ws(); return p === n; } };
  }

  function kernel_imaginary_unit(c) {
    return c === 'i' || c === 'I' || c === 'j' || c === 'J';
  }

  // A slash denominator of zero fails while the value is being built, as
  // CRuby's parse_numeric does: the parser answers this marker and the
  // kernels turn it into the ZeroDivisionError ("1/0b2" divides 1 by the
  // parsed 0 before the trailing "b2" is even looked at).
  function kernel_zero_division() {
    return { $$kernel_zde: true };
  }

  Opal.kernel_parse_complex = function (str, lenient) {
    var k = kernel_number_parser(str, lenient);

    k.skip_ws();
    var real = k.number(false, true, true), result;

    if (real !== null && real.$$kernel_zde) return real;
    if (real === null) {
      // a bare imaginary: [+-]? i
      if (k.char() === '+' || k.char() === '-') k.eat(1);
      var sign = k.char(-1) === '-' ? -1 : 1;
      if (!kernel_imaginary_unit(k.char())) return nil;
      k.eat(1);
      result = #{::Complex.new(0, `sign`)};
    } else if (kernel_imaginary_unit(k.char())) {
      // "7i" is the imaginary unit times the number
      k.eat(1);
      result = #{::Complex.new(0, `real`)};
    } else if (k.char() === '@') {
      // polar m@a, both sides attached; a missing theta only falls back to
      // the modulus in the lenient String#to_c shape ("79@" => 79+0i)
      k.eat(1);
      var theta = k.number(false, false, true);
      if (theta !== null && theta.$$kernel_zde) return theta;
      if (theta === null) {
        if (!lenient) return nil;
        result = real;
      } else {
        result = #{::Complex.polar(`real`, `theta`)};
      }
    } else if (k.char() === '+' || k.char() === '-') {
      // the imaginary tail: [+-] n [n/d] i, or a bare [+-] i ("79+i").
      // The sign stays with the number: "-2/3" parses attached as -2/3, so
      // the value is never negated in JavaScript (Rational values are boxed
      // objects and a JS unary minus over one answers NaN).
      var sign2 = k.char() === '-' ? -1 : 1;
      k.eat(1);
      var imag = k.number(false, true, false);
      if (imag !== null && imag.$$kernel_zde) return imag;
      if (imag !== null && kernel_imaginary_unit(k.char())) {
        k.eat(1);
        result = #{::Complex.new(`real`, `sign2 === -1 ? imag['$-@']() : imag`)};
      } else if (imag === null && kernel_imaginary_unit(k.char())) {
        // "79+i": a sign and a unit with no number (number() rewound to
        // just after the sign it consumed)
        k.eat(1);
        result = #{::Complex.new(`real`, `sign2`)};
      } else if (lenient) {
        // "1+2"/"1-" keep the real part and drop the tail ("1+2".to_c is
        // (1+0i)); the strict Kernel#Complex rejects it instead
        result = real;
      } else {
        return nil;
      }
    } else {
      result = real;
    }

    if (!lenient && !k.eat_ws_and_check_end()) return nil;
    return result;
  };

  Opal.kernel_parse_rational = function (str) {
    var k = kernel_number_parser(str);
    k.skip_ws();
    var value = k.number(true, true, true);
    if (value !== null && value.$$kernel_zde) return value;
    if (value === null) return nil;
    if (!k.eat_ws_and_check_end()) return nil;
    return value;
  };

  // String#to_r's shape: an exact-decimal number prefix with no full-string
  // check; answers null when nothing numeric starts the string
  Opal.kernel_to_r = function (str) {
    var k = kernel_number_parser(str, true);
    k.skip_ws();
    return k.number(true, true, true);
  };
}
