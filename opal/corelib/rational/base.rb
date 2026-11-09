# backtick_javascript: true
# helpers: pop_exception

module ::Kernel
  # Kernel.Rational / Kernel#Rational, mirroring CRuby's ruby_rational_new:
  # strict String parsing through Opal.kernel_parse_rational, exact decimal
  # values, and the exception: keyword contract.
  def self.Rational(numerator, denominator = undefined, exception: true)
    unless exception == true || exception == false
      ::Kernel.raise ::ArgumentError, "expected true or false as exception: #{exception.inspect}"
    end

    %x{
      var ex = exception, has_den = denominator !== undefined;

      function convert_error (value, detail) {
        if (!ex) return nil;
        var cname = value === nil ? 'nil' : String(value.$class()['$name']());
        var message = 'can\'t convert ' + cname + ' into Rational' + detail;
        #{::Kernel.raise ::TypeError, `message`};
      }

      function check_string (str) {
        var enc = str['$encoding']();
        if (!enc['$ascii_compatible?']()) {
          var emsg = 'ASCII incompatible encoding: ' + String(enc.$name());
          #{::Kernel.raise ::Encoding::CompatibilityError, `emsg`};
        }
        // boxed strings are new String(...) wrappers: valueOf, not $$content
        var raw = typeof str === 'string' ? str : str.valueOf();
        if (raw.indexOf('\0') !== -1) {
          if (!ex) return nil;
          #{::Kernel.raise ::ArgumentError, 'string contains null byte'};
        }
        var value = Opal.kernel_parse_rational(str);
        if (value !== nil && value.$$kernel_zde) {
          // "1/0" divides while parsing; Kernel#Rational(exception: false)
          // swallows this one, unlike the two-argument form
          if (!ex) return nil;
          #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'};
        }
        if (value === nil) {
          if (!ex) return nil;
          var message = 'invalid value for convert(): ' + String(str.$inspect());
          #{::Kernel.raise ::ArgumentError, `message`};
        }
        return value;
      }

      if (numerator === nil || denominator === nil) {
        if (!ex) return nil;
        #{::Kernel.raise ::TypeError, "can't convert nil into Rational"};
      }

      if (numerator.$$is_string) {
        numerator = check_string(numerator);
        if (numerator === nil) return nil;
      }
      if (has_den && denominator.$$is_string) {
        denominator = check_string(denominator);
        if (denominator === nil) return nil;
      }

      function from_numeric (value, for_denominator) {
        // Integer and Rational pass through: Rational(1) is Rational(1, 1)
        if (Opal.is_a(value, #{::Integer})) return value;
        if (Opal.is_a(value, #{::Rational})) return value;
        if (Opal.is_a(value, #{::Complex})) {
          // Rational(Complex(1,0)) answers the real part's Rational, and a
          // Complex denominator with an imaginary part answers a Complex
          if (value['$imag']()['$=='](0)) return from_numeric(value['$real'](), for_denominator);
          if (for_denominator) return value;
          var rmessage = 'can\'t convert ' + String(value.$to_s()) + ' into Rational';
          #{::Kernel.raise ::RangeError, `rmessage`};
        }
        if (Opal.is_a(value, #{::Numeric})) {
          if (!value['$real?']()) {
            var rmessage2 = 'can\'t convert ' + String(value.$to_s()) + ' into Rational';
            #{::Kernel.raise ::RangeError, `rmessage2`};
          }
          return value['$to_r']();
        }
        return nil; // not a Numeric: the conversion fallback below answers
      }

      function to_r_fallback (value) {
        // Only the protocol miss (to_r/to_int answering wrongly, or the
        // method being missing at all) converts to a TypeError: an exception
        // raised inside them propagates, as CRuby's does.
        if (value['$respond_to?']('to_r')) {
          var converted;
          try {
            converted = value['$to_r']();
          } catch (e) {
            $pop_exception(e);
            if (!ex) return nil;
            if (!Opal.is_a(e, #{::NoMethodError})) throw e;
            return convert_error(value, '');
          }
          if (Opal.is_a(converted, #{::Rational}) || Opal.is_a(converted, #{::Numeric}))
            return converted;
          if (!ex) return nil;
          var given = String(converted.$class()['$name']());
          var owner = String(value.$class()['$name']());
          return convert_error(value, ' (' + owner + '#to_r gives ' + given + ')');
        }
        if (value['$respond_to?']('to_int')) {
          var as_int;
          try {
            as_int = value['$to_int']();
          } catch (e) {
            $pop_exception(e);
            if (!ex) return nil;
            if (!Opal.is_a(e, #{::NoMethodError})) throw e;
            return convert_error(value, '');
          }
          if (Opal.is_a(as_int, #{::Integer})) return as_int;
          if (!ex) return nil;
          return convert_error(value, '');
        }
        return convert_error(value, '');
      }

      var num_raw = numerator; // the original for the fallback's error message
      numerator = from_numeric(numerator, false);
      if (numerator === nil) {
        numerator = to_r_fallback(num_raw);
        if (numerator === nil) return nil; // swallowed by exception: false
      }

      if (has_den) {
        var den_raw = denominator; // the original for the fallback's message
        denominator = from_numeric(denominator, true);
        if (denominator === nil) denominator = to_r_fallback(den_raw);
        if (denominator === nil || numerator === nil) return nil; // swallowed
      }

      // ZeroDivisionError is never swallowed by exception: false
      if (has_den && denominator['$=='](0))
        #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'};

      if (!has_den) {
        if (Opal.is_a(numerator, #{::Rational})) return numerator;
        if (Opal.is_a(numerator, #{::Integer})) return #{::Rational.new(`numerator`, 1)};
        return numerator; // the to_r of a Float or another Numeric
      }

      if (Opal.is_a(numerator, #{::Integer}) && Opal.is_a(denominator, #{::Integer})) {
        // 0 - x rather than -x: JS unary minus answers -0, which would print
        // as "-0.0" once reduce() has moved it through the Float helpers
        if (denominator < 0) { numerator = 0 - numerator; denominator = 0 - denominator; }
        return #{::Rational.reduce(`numerator`, `denominator`)};
      }

      if (Opal.is_a(numerator, #{::Complex}) || Opal.is_a(denominator, #{::Complex}))
        return #{`numerator` / `denominator`};

      return #{`numerator`.to_r / `denominator`};
    }
  end

  def Rational(numerator, denominator = undefined, exception: true)
    ::Kernel.Rational(numerator, denominator, exception: exception)
  end
end

class ::String
  def to_r
    ::Rational.from_string(self)
  end
end
