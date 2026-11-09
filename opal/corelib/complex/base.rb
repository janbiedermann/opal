# backtick_javascript: true
# helpers: pop_exception

module ::Kernel
  # Kernel.Complex / Kernel#Complex, mirroring CRuby's ruby_complex_new.
  # String arguments go through Opal.kernel_parse_complex (the strict
  # counterpart of the String#to_c prefix parse, like CRuby's
  # parse_numeric plus the full-string check).
  def self.Complex(real, imag = undefined, exception: true)
    unless exception == true || exception == false
      ::Kernel.raise ::ArgumentError, "expected true or false as exception: #{exception.inspect}"
    end

    %x{
      var ex = exception, one_arg = (imag === undefined);

      function convert_error (value) {
        if (!ex) return nil;
        var cname = value === nil ? 'nil' : String(value.$class()['$name']());
        var message = 'can\'t convert ' + cname + ' into Complex';
        #{::Kernel.raise ::TypeError, `message`};
      }

      function parse_error (str) {
        if (!ex) return nil;
        var message = 'invalid value for convert(): ' + String(str.$inspect());
        #{::Kernel.raise ::ArgumentError, `message`};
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
        var value = Opal.kernel_parse_complex(str);
        if (value !== nil && value.$$kernel_zde)
          #{::Kernel.raise ::ZeroDivisionError, 'divided by 0'}; // never swallowed
        if (value === nil) return parse_error(str);
        return value;
      }

      if (real === nil || imag === nil) {
        if (!ex) return nil;
        #{::Kernel.raise ::TypeError, "can't convert nil into Complex"};
      }

      if (real.$$is_string) {
        real = check_string(real);
        if (real === nil) return nil; // swallowed by exception: false
      }
      if (imag !== undefined && imag.$$is_string) {
        imag = check_string(imag);
        if (imag === nil) return nil;
      }

      if (one_arg) {
        if (Opal.is_a(real, #{::Numeric})) {
          if (real['$real?']()) return #{::Complex.new(`real`, 0)};
          return real;
        }
        if (real['$respond_to?']('to_c')) {
          var converted;
          try {
            converted = real['$to_c']();
          } catch (e) {
            // a protocol miss converts to a TypeError, an exception raised
            // inside to_c propagates, as CRuby's does
            $pop_exception(e);
            if (!ex) return nil;
            if (!Opal.is_a(e, #{::NoMethodError})) throw e;
            return convert_error(real);
          }
          if (Opal.is_a(converted, #{::Complex})) return converted;
          if (Opal.is_a(converted, #{::Numeric}))
            return converted['$real?']() ? #{::Complex.new(`converted`, 0)} : converted;
          return convert_error(real);
        }
        return convert_error(real);
      }

      if (Opal.is_a(real, #{::Numeric}) && Opal.is_a(imag, #{::Numeric})) {
        if (real['$real?']() && imag['$real?']()) return #{::Complex.new(`real`, `imag`)};
        return #{`real` + `imag` * ::Complex.new(0, 1)};
      }

      if (!Opal.is_a(real, #{::Numeric}))
        #{::Kernel.raise ::TypeError, 'not a real'}; // not swallowed, as in CRuby

      return convert_error(imag);
    }
  end

  def Complex(real, imag = undefined, exception: true)
    ::Kernel.Complex(real, imag, exception: exception)
  end
end

class ::String
  def to_c
    ::Complex.from_string(self)
  end
end
