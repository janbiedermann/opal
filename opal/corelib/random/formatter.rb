# backtick_javascript: true
# use_strict: true

require 'base64'

class ::Random
  module self::Formatter
    def hex(count = nil)
      count = ::Random._verify_count(count)
      %x{
        var bytes = #{bytes(count)};
        var out = "";
        for (var i = 0; i < #{count}; i++) {
          out += bytes.charCodeAt(i).toString(16).padStart(2, '0');
        }
        return #{`out`.encode('US-ASCII')};
      }
    end

    def random_bytes(count = nil)
      bytes(count)
    end

    def base64(count = nil)
      ::Base64.strict_encode64(random_bytes(count)).encode('US-ASCII')
    end

    def urlsafe_base64(count = nil, padding = false)
      ::Base64.urlsafe_encode64(random_bytes(count), padding: padding).encode('US-ASCII')
    end

    def uuid
      str = hex(16).split('')
      str[12] = '4'
      str[16] = `(parseInt(#{str[16]}, 16) & 3 | 8).toString(16)`
      str = [str[0...8], str[8...12], str[12...16], str[16...20], str[20...32]]
      str = str.map(&:join)
      str.join('-')
    end

    # Implemented in terms of `#bytes` for SecureRandom, but Random overrides this
    # method to implement `#bytes` in terms of `#random_float`. Not part of standard
    # Ruby interface - use random_number for portability.
    def random_float
      bs = bytes(4)
      num = 0
      4.times do |i|
        num <<= 8
        num |= bs[i].ord
      end
      # (the word must be masked: the raw 4 bytes answer up to 2**32-1 and
      # dividing by 2**31 gave 1.0 or even 2.0 nearly half the time)
      (num & 0x7fffffff) / 0x80000000
    end

    # CRuby's rand_range (random.c): the Range arm sends #- to the end,
    # takes #to_int (or #to_float) on the length, draws an integer or a
    # float, then adds the begin back at Ruby level - so a custom element
    # class answers its own type (the rand_spec "supports custom object
    # types" pin) and a Float length takes the continuous float path.
    def random_range(limit)
      min = limit.begin
      max = limit.end
      return nil if min.nil? || max.nil?
      excl = limit.exclude_end?

      vmax = max - min
      vmax = vmax.to_int if !vmax.is_a?(Float) && vmax.respond_to?(:to_int)

      v = nil
      if vmax.is_a?(Integer)
        m = vmax - (excl ? 1 : 0)
        v = random_int_upto(m + 1) if m >= 0
      elsif (f = vmax.is_a?(Float) ? vmax : (vmax.to_float if vmax.respond_to?(:to_float)))
        if f.infinite?
          # the CRuby infinite-range shape: scale the draw onto the
          # begin..end mid-point
          minf = Float(min) / 2.0
          maxf = Float(max) / 2.0
          mid = maxf + minf
          f = maxf - minf
          scale = 2
        else
          raise ArgumentError, 'invalid argument' if f.nan?
          mid = 0.5
          scale = 1
        end
        if f > 0
          r = random_float
          v = scale > 1 ? ((r - 0.5) * f) * scale + mid : r * f
        elsif f == 0 && !excl
          v = 0.0
        end
      end

      return nil if v.nil?
      if v.is_a?(Float)
        # CRuby's T_FLOAT arm adds the two floats directly when the begin
        # is a number (rb_check_to_float answers for primitives; a custom
        # begin is only converted when it has #to_float), and only else
        # sends #+ to the begin
        return v + min if min.is_a?(Numeric)
        return v + min.to_float if min.respond_to?(:to_float)
      end
      min + v
    end

    # Uniform integer in [0, n - 1] - CRuby's random_ulong_limited(n - 1).
    def random_int_upto(n)
      `var v = Math.floor(#{random_float} * n); return v < n ? v : n - 1`
    end

    def random_number(limit = undefined)
      %x{
        function randomFloat() {
          return #{random_float};
        }

        function randomInt(max) {
          var v = Math.floor(randomFloat() * max);
          // (the product can round onto max itself - CRuby always answers
          // strictly below the limit; max - 1 keeps that for every Integer
          // Opal can represent)
          return v < max ? v : max - 1;
        }

        function randomRange() {
          return #{self.random_range(limit)};
        }

        if (limit == null) {
          return randomFloat();
        } else if (limit.$$is_range) {
          return randomRange();
        } else if (limit.$$is_number) {
          if (limit <= 0) {
            #{::Kernel.raise ::ArgumentError, "invalid argument - #{limit}"}
          }

          if (limit % 1 === 0) {
            // integer
            return randomInt(limit);
          } else {
            return randomFloat() * limit;
          }
        } else {
          limit = Opal.coerce_to_or_raise(limit, Opal.Integer, "to_int");

          if (limit <= 0) {
            #{::Kernel.raise ::ArgumentError, "invalid argument - #{limit}"}
          }

          return randomInt(limit);
        }
      }
    end

    def alphanumeric(count = nil)
      count = Random._verify_count(count)
      map = ['0'..'9', 'a'..'z', 'A'..'Z'].map(&:to_a).flatten
      ::Array.new(count) do |i|
        map[random_number(map.length)]
      end.join
    end
  end

  include ::Random::Formatter
  extend ::Random::Formatter
end
