# helpers: slice, deny_frozen_access, coerce_to_or_raise, respond_to
# backtick_javascript: true
# use_strict: true

require 'corelib/comparable'

class ::Time < `Date`
  include ::Comparable

  %x{
    var days_of_week = #{%w[Sunday Monday Tuesday Wednesday Thursday Friday Saturday Sunday]},
        short_days   = #{%w[Sun Mon Tue Wed Thu Fri Sat]},
        short_months = #{%w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec]},
        long_months  = #{%w[January February March April May June July August September October November December]};

    // A Time is a JS Date carrying tag properties:
    //   timezone: the UTC offset in *seconds*, or null for the host local zone
    //   utc_flag: true only for an explicit UTC time (Time.utc, "Z", "UTC",
    //             "-00:00"); false for local and for fixed-offset times
    //   zone:     a user timezone object (#local_to_utc / #utc_to_local)
    //   subsec:   the fraction of the running second as an exact Rational in
    //             [0, 0.001) - whole milliseconds already live in the Date -
    //             or null; the exact instant is getTime()/1000 + subsec
    //   exact:    true when subsec came from exact input (Integer, Rational,
    //             parsed digits), false when it came from a Float

    function time_tag(result, timezone, utc_flag, zone, subsec, exact) {
      result.$$timezone = (timezone === undefined || timezone === nil || timezone === null) ? null : timezone;
      result.$$utc_flag = utc_flag === true;
      if (zone !== undefined && zone !== null && zone !== nil) result.$$zone = zone;
      if (subsec !== undefined && subsec !== null && subsec !== nil) {
        result.$$subsec = subsec;
        result.$$exact  = exact === true;
      }
      return result;
    }

    function time_copy_tag(result, src) {
      result.$$timezone = (src.$$timezone === undefined) ? null : src.$$timezone;
      result.$$utc_flag = src.$$utc_flag === true;
      if (src.$$zone !== undefined && src.$$zone !== null) result.$$zone = src.$$zone;
      if (src.$$subsec !== undefined && src.$$subsec !== null) {
        result.$$subsec = src.$$subsec;
        result.$$exact  = src.$$exact === true;
      }
      return result;
    }

    function time_retag(result, klass) {
      var proto = klass && klass.$$prototype;
      if (proto === undefined || proto === Date.prototype) return result;

      // (a duplicated bridged class - Time.dup - gets an Opal prototype
      // that does not chain from Date.prototype; relink it once so its
      // instances keep the JavaScript Date methods Time runs through)
      var chain = proto;
      while (chain !== null && chain !== Date.prototype) {
        chain = Object.getPrototypeOf(chain);
      }
      if (chain === null) Object.setPrototypeOf(proto, Date.prototype);

      Object.setPrototypeOf(result, proto);
      return result;
    }

    // The Time-like UTC view of the instant handed to the timezone object
    // protocol: parts read as UTC, no sub-second, isdst false, zone "UTC".
    function timelike_utc(ms) {
      var d = new Date(ms);
      d.$$timezone = 0;
      d.$$utc_flag = true;
      return d;
    }

    function zone_type_error(value) {
      var name = value && value.$class ? value.$class().$name() : typeof value;
      Opal.Kernel.$raise(Opal.TypeError, "can't convert " + name + " into an exact number");
    }

    // The epoch seconds of a value returned by #local_to_utc: a Time through
    // its true instant (so the result's own offset shows up as the offset
    // difference), anything else through #to_i; neither answers the
    // TypeError CRuby raises.
    function timeish_epoch(r) {
      if (r instanceof Date) return r.getTime() / 1000;
      if (r !== nil && r !== null && $respond_to(r, '$to_i')) return r.$to_i();
      zone_type_error(r);
    }

    // The wall-clock epoch of a value returned by #utc_to_local: a Time
    // reads through its own zone (its parts are the local parts of the
    // result), anything else through #to_i.
    function timeish_wall(r) {
      if (r instanceof Date) {
        var off = (typeof r.$$timezone === "number") ? r.$$timezone
                                                  : (r.$$utc_flag ? 0 : -r.getTimezoneOffset() * 60);
        return r.getTime() / 1000 + off;
      }
      if (r !== nil && r !== null && $respond_to(r, '$to_i')) return r.$to_i();
      zone_type_error(r);
    }

    function offset_range_error() {
      Opal.Kernel.$raise(Opal.ArgumentError, "utc_offset out of range");
    }

    // (JS Dates end at year 275760; a year beyond answers Invalid Date, and
    // CRuby's "argument out of range" shape stands in for its wider calendar)
    function date_range_error() {
      Opal.Kernel.$raise(Opal.ArgumentError, "argument out of range");
    }

    function grammar_error(spec) {
      Opal.Kernel.$raise(Opal.ArgumentError,
        '"+HH:MM", "-HH:MM", "UTC" or "A".."I","K".."Z" expected for utc_offset: ' + spec);
    }

    // The zone argument grammar of CRuby 4: "+HH", "+HHMM", "+HH:MM",
    // "+HHMMSS", "+HH:MM:SS" (minutes and seconds two digits, 0-59), "Z",
    // "UTC", "-00:00" (an unknown-zone UTC), the single *uppercase* letter
    // military zones A-I and K-Z, and a number as seconds. Answers
    // {t: seconds, flag: true for the UTC-flag spellings} or nil for
    // anything else; a sign-shape offset out of the 24 h range answers the
    // "utc_offset out of range" error instead, and an ungrammatical String
    // {grammar: true} so the caller raises with the value at hand.
    function parse_zone_spec(spec) {
      var m, sign, hours, minutes, seconds, total;

      if (spec.$$is_string) {
        // (a String whose encoding is not ASCII compatible never parses -
        // the caller answers its ArgumentError)
        var enc = spec.encoding;
        if (enc !== undefined && enc !== null && !enc['$ascii_compatible?']()) {
          return { grammar: true };
        }
        spec = spec.valueOf();
      }
      if (typeof spec === "string") {
        if (spec === "Z" || spec === "UTC") return { t: 0, flag: true };
        if (/^-00:?(00(?::?00)?)?$/.test(spec)) return { t: 0, flag: true };
        if ((m = /^([+-])(\d\d)(?::?([0-5]\d)(?::?([0-5]\d))?)?$/.exec(spec))) {
          sign    = m[1] === "-" ? -1 : 1;
          hours   = +m[2];
          minutes = m[3] === undefined ? 0 : +m[3];
          seconds = m[4] === undefined ? 0 : +m[4];
          total   = sign * (hours * 3600 + minutes * 60 + seconds);
          if (Math.abs(total) >= 86400) offset_range_error();
          return { t: total, flag: sign < 0 && total === 0 };
        }
        if (/^[A-Z]$/.test(spec) && spec !== "J") {
          hours = spec.charCodeAt(0) - 64;
          // A-I are +1..+9 h, K-M +10..+12 h, N-Y -1..-12 h, Z zero
          if (hours <= 9)       total = hours * 3600;
          else if (hours <= 13) total = (hours - 1) * 3600;
          else                  total = -(hours - 13) * 3600;
          return { t: total, flag: false };
        }
        return { grammar: true };
      }

      if (typeof spec === "number") {
        if (Math.abs(spec) >= 86400) offset_range_error();
        return { t: spec, flag: false };
      }

      if (Opal.is_a(spec, #{::Rational})) {
        var v = spec.$to_f();
        if (Math.abs(v) >= 86400) offset_range_error();
        return { t: v, flag: false };
      }

      return nil;
    }

    // Runs the timezone object's #local_to_utc over a Time-like UTC view of
    // the local parts and answers the UTC offset it implies; #new is the only
    // builder that needs #local_to_utc.
    function zone_offset_from_local(zone_obj, local_ms) {
      if (zone_obj === nil || zone_obj === null || !$respond_to(zone_obj, '$local_to_utc')) {
        zone_type_error(zone_obj);
      }
      var e      = Math.floor(local_ms / 1000);
      var epoch  = timeish_epoch(zone_obj.$local_to_utc(timelike_utc(e * 1000)));
      var offset = e - epoch;
      if (Math.abs(offset) >= 86400) offset_range_error();
      return offset;
    }

    // #utc_to_local over a Time-like UTC view of the instant: what now, at,
    // getlocal and localtime use to learn the offset of a timezone object.
    function zone_offset_from_utc(zone_obj, utc_ms) {
      if (zone_obj === nil || zone_obj === null || !$respond_to(zone_obj, '$utc_to_local')) {
        zone_type_error(zone_obj);
      }
      var e      = Math.floor(utc_ms / 1000);
      var epoch  = timeish_wall(zone_obj.$utc_to_local(timelike_utc(e * 1000)));
      var offset = epoch - e;
      if (Math.abs(offset) >= 86400) offset_range_error();
      return offset;
    }

    // The offset of a timezone object over a time: the protocol methods
    // decide it, never the object's #utc_offset (a result's #zone and
    // #utc_offset are ignored spellings). Constructing a tagged time stores
    // the computed number, so this only answers for tags built without one.
    function zone_offset_at(t) {
      var zone = t.$$zone, wall_ms;

      if (typeof t.$$timezone === "number") return t.$$timezone;

      wall_ms = Math.floor(t.getTime() / 1000) * 1000;

      if ($respond_to(zone, '$utc_to_local')) {
        return timeish_wall(zone.$utc_to_local(timelike_utc(wall_ms))) - wall_ms / 1000;
      }

      if ($respond_to(zone, '$local_to_utc')) {
        return wall_ms / 1000 - timeish_epoch(zone.$local_to_utc(timelike_utc(wall_ms)));
      }

      return 0;
    }

    // The local wall-clock parts of the current instant as a UTC ms count:
    // the Time-like #local_to_utc wants for Time.new(in: zone).
    // A 32-bit little-endian int as four characters (the marshal Time body
    // and its zone-name part are byte strings built by hand).
    function put_u32le(v) {
      v = v % 0x100000000;
      if (v < 0) v += 0x100000000;
      return String.fromCharCode(v & 0xFF, (v >>> 8) & 0xFF,
                                 (v >>> 16) & 0xFF, (v >>> 24) & 0xFF);
    }

    function get_u32le(s, i) {
      return s.charCodeAt(i) + s.charCodeAt(i + 1) * 0x100 +
             s.charCodeAt(i + 2) * 0x10000 + s.charCodeAt(i + 3) * 0x1000000;
    }

    function local_now_ms() {
      var d = new Date();
      return Date.UTC(d.getFullYear(), d.getMonth(), d.getDate(),
                      d.getHours(), d.getMinutes(), d.getSeconds());
    }
  }

  # @private
  def self.at(seconds, frac = undefined, unit = :microsecond, **kwargs)
    extra = kwargs.keys.reject { |k| k == :in }
    unless extra.empty?
      ::Kernel.raise ::ArgumentError, "unknown keyword: :#{extra.first}"
    end

    %x{
      var result, tag, parts, whole, subsec, exact;
      var in_kw = #{kwargs[:in].nil? ? nil : `kwargs['$[]']("in")`};

      if (#{::Time === seconds}) {
        if (frac !== undefined) {
          #{::Kernel.raise ::TypeError, "can't convert Time into an exact number"}
        }
        result = new Date(seconds.getTime());
        time_copy_tag(result, seconds);
        if (in_kw !== nil) {
          tag = parse_zone_spec(in_kw);
          if (tag === nil) tag = { t: zone_offset_from_utc(in_kw, result.getTime()), flag: false, zone: in_kw };
          else if (tag.grammar === true) grammar_error(in_kw);
          else tag = { t: tag.t, flag: tag.flag, zone: nil };
          result.$$timezone = tag.t;
          result.$$utc_flag = tag.flag;
          if (tag.zone !== nil) result.$$zone = tag.zone;
          else delete result.$$zone;
        }
        return time_retag(result, #{self});
      }

      if (!seconds.$$is_number && !Opal.is_a(seconds, #{::Rational})) {
        if (seconds === nil || seconds.$$is_string) zone_type_error(seconds);
        // (CRuby: #to_r only when #to_int answers as well, else a bare
        // #to_int coerces, and neither gets the TypeError)
        if ($respond_to(seconds, '$to_r')) {
          if (!$respond_to(seconds, '$to_int')) zone_type_error(seconds);
          seconds = seconds.$to_r();
        } else if ($respond_to(seconds, '$to_int')) {
          seconds = seconds.$to_int();
        } else {
          zone_type_error(seconds);
        }
      }

      parts  = #{_split_exact(`seconds`)};
      whole  = parts[0];
      subsec = parts[1];
      exact  = parts[2];

      if (frac !== undefined) {
        if (!frac.$$is_number && !Opal.is_a(frac, #{::Rational})) {
          if (frac === nil || frac.$$is_string) zone_type_error(frac);
          if ($respond_to(frac, '$to_r')) {
            if (!$respond_to(frac, '$to_int')) zone_type_error(frac);
            frac = frac.$to_r();
          } else if ($respond_to(frac, '$to_int')) {
            frac = frac.$to_int();
          } else {
            zone_type_error(frac);
          }
        }

        var unit_div;
        switch (#{unit}) {
          case "millisecond": unit_div = 1000; break;
          case "microsecond": case "usec": unit_div = 1000000; break;
          case "nanosecond": case "nsec": unit_div = 1000000000; break;
          default:
            #{::Kernel.raise ::ArgumentError, "unexpected unit: #{unit}"}
        }

        // (the second argument keeps Rational exactness: Time.at(0, 999999)
        // counts microseconds and CRuby's #subsec answers their exact
        // fraction, so no Ruby-style integer division may enter here)
        var frac_exact = !(typeof frac === "number" && !Number.isInteger(frac));
        if (typeof frac === "number") frac = #{_exact_rational(`frac`)};
        var divided = frac['$/'](unit_div);

        subsec = (subsec === nil) ? divided : subsec['$+'](divided);
        var carry = subsec.$floor();
        whole  = whole + carry;
        subsec = subsec['$-'](carry);
        if (subsec['$=='](0)) subsec = nil;
        exact  = exact && frac_exact;
      }

      var ms = whole * 1000;
      if (subsec !== nil) {
        var cm = #{::Time._carry_ms(`subsec`)};
        ms     = ms + cm[0];
        subsec = cm[1];
      }

      result = new Date(ms);
      // (CRuby spans years beyond the JS Date calendar; those instants get
      // its "argument out of range" shape rather than an Invalid Date)
      if (isNaN(result.getTime())) date_range_error();

      tag = null;
      if (in_kw !== nil) {
        tag = parse_zone_spec(in_kw);
        if (tag === nil) tag = { t: zone_offset_from_utc(in_kw, ms), flag: false, zone: in_kw };
        else if (tag.grammar === true) grammar_error(in_kw);
        else tag = { t: tag.t, flag: tag.flag, zone: nil };
      }

      if (tag !== null) {
        return time_retag(time_tag(result, tag.t, tag.flag, tag.zone, subsec, exact), #{self});
      }
      return time_retag(time_tag(result, null, false, nil, subsec, exact), #{self});
    }
  end

  %x{
    function time_params(year, month, day, hour, min, sec) {
      if (year.$$is_string) {
        year = parseInt(year, 10);
      } else {
        year = $coerce_to_or_raise(year, Opal.Integer, "to_int");
      }

      if (month === nil) {
        month = 1;
      } else if (!month.$$is_number) {
        if (#{`month`.respond_to?(:to_str)}) {
          month = #{`month`.to_str};
          switch (month.toLowerCase()) {
          case 'jan': month =  1; break;
          case 'feb': month =  2; break;
          case 'mar': month =  3; break;
          case 'apr': month =  4; break;
          case 'may': month =  5; break;
          case 'jun': month =  6; break;
          case 'jul': month =  7; break;
          case 'aug': month =  8; break;
          case 'sep': month =  9; break;
          case 'oct': month = 10; break;
          case 'nov': month = 11; break;
          case 'dec': month = 12; break;
          default: month = #{`month`.to_i};
          }
        } else {
          month = $coerce_to_or_raise(month, Opal.Integer, "to_int");
        }
      }

      if (month < 1 || month > 12) {
        #{::Kernel.raise ::ArgumentError, "mon out of range"}
      }
      month = month - 1;

      if (day === nil) {
        day = 1;
      } else if (day.$$is_string) {
        day = parseInt(day, 10);
      } else {
        day = $coerce_to_or_raise(day, Opal.Integer, "to_int");
      }

      // (days 1..31 are accepted and the calendar rolls over - Time.utc(1999,
      // 2, 31) is March 3; day 0 answers "mday out of range" and a day past
      // 31 answers "argument out of range")
      if (day < 0 || day > 31) {
        #{::Kernel.raise ::ArgumentError, "argument out of range"}
      }
      if (day === 0) {
        #{::Kernel.raise ::ArgumentError, "mday out of range"}
      }

      if (hour === nil) {
        hour = 0;
      } else if (hour.$$is_string) {
        hour = parseInt(hour, 10);
      } else {
        hour = $coerce_to_or_raise(hour, Opal.Integer, "to_int");
      }

      if (hour < 0) {
        #{::Kernel.raise ::ArgumentError, "argument out of range"}
      }
      if (hour > 24) {
        #{::Kernel.raise ::ArgumentError, "hour out of range"}
      }

      if (min === nil) {
        min = 0;
      } else if (min.$$is_string) {
        min = parseInt(min, 10);
      } else {
        min = $coerce_to_or_raise(min, Opal.Integer, "to_int");
      }

      if (min < 0) {
        #{::Kernel.raise ::ArgumentError, "argument out of range"}
      }
      if (min > 59) {
        #{::Kernel.raise ::ArgumentError, "min out of range"}
      }

      if (sec === undefined || sec === nil) {
        sec = 0;
      } else if (!sec.$$is_number && !Opal.is_a(sec, #{::Rational})) {
        if (sec.$$is_string) sec = parseInt(sec, 10);
        else sec = $coerce_to_or_raise(sec, Opal.Integer, "to_int");
      }

      // (CRuby: 60 is the leap second and stays, 61..63 answer "sec out of
      // range", anything wider (and any negative value) answers the generic
      // "argument out of range")
      if (Opal.is_a(sec, #{::Rational})) {
        if (sec['$<'](0) || sec['$>='](64)) {
          #{::Kernel.raise ::ArgumentError, "argument out of range"}
        }
        if (sec['$>='](61)) {
          #{::Kernel.raise ::ArgumentError, "sec out of range"}
        }
      } else if (sec < 0 || sec >= 64) {
        #{::Kernel.raise ::ArgumentError, "argument out of range"}
      } else if (sec >= 61) {
        #{::Kernel.raise ::ArgumentError, "sec out of range"}
      }

      return [year, month, day, hour, min, sec];
    }
  }

  # @private
  # Splits an exact seconds value into [whole seconds, sub-second Rational or
  # nil, exactness flag]. Floats keep their binary value as the sub-second,
  # which is what CRuby's #subsec answers for them, but mark it inexact.
  def self._split_exact(x)
    if x.is_a?(::Integer)
      [x, nil, true]
    elsif x.is_a?(::Rational)
      i = x.floor
      f = x - i
      [i, f.zero? ? nil : f, true]
    elsif x.is_a?(::Float)
      # (CRuby answers FloatDomainError for the non-finite floats)
      unless x.finite?
        ::Kernel.raise ::FloatDomainError, x.infinite? ? (x.negative? ? '-Infinity' : 'Infinity') : 'NaN'
      end

      # (CRuby splits the float exactly: its to_r minus the whole seconds,
      # not the rounded float difference of x - floor(x))
      r = x.to_r
      i = r.floor
      f = r - i
      [i, f.zero? ? nil : f, false]
    elsif x.is_a?(::Numeric)
      [x.to_i, nil, true]
    else
      [x.to_int, nil, true]
    end
  end

  # @private
  # Moves the whole milliseconds of a Rational sub-second into the ms count:
  # answers [extra_ms, remaining subsec Rational or nil].
  def self._carry_ms(subsec)
    return [0, nil] if subsec.nil?
    extra = (subsec * 1000).floor
    rest  = subsec - Rational(extra, 1000)
    [extra, rest.zero? ? nil : rest]
  end

  # @private
  # The exact Rational of a Number (a Float keeps its binary value).
  def self._exact_rational(x)
    x.is_a?(::Rational) ? x : x.to_r
  end

  # @private
  # The whole seconds and the Rational sub-second a sec argument plus the
  # usec (microsecond) argument add up to, as [whole, Rational or nil,
  # exact]; the string "range" answers when the usec leaves its millionths
  # bounds.
  def self._split_usecs(sec, usec)
    unless usec.nil? || usec.is_a?(::Numeric)
      ::Kernel.raise ::TypeError, "can't convert #{usec.class} into an exact number"
    end

    exact  = !(sec.is_a?(::Float) || usec.is_a?(::Float))
    whole  = 0
    total  = nil

    if !sec.nil? && sec != 0
      r     = sec.to_r
      i     = r.floor
      f     = r - i
      whole = i
      total = f.zero? ? nil : f
    end

    unless usec.nil?
      u = usec.to_r
      return 'range' if u >= 1_000_000 || u < 0
      ur     = u / 1_000_000
      whole += ur.floor
      f       = ur - ur.floor
      total   = total.nil? ? f : total + f
      total   = nil if total&.zero?
    end

    [whole, total, exact]
  end

  # @private
  # Resolves the utc_offset positional or in: keyword of new into a zone tag
  # {t:, flag:, zone:}; nil answering null for the host local zone. A
  # timezone object answers through the #local_to_utc protocol over the local
  # parts; an unknown String goes through .find_timezone when the subject
  # class implements it, as marshaled zone names do.
  #
  # @param local_ms the UTC ms of the local parts, for #local_to_utc
  def self._zone_tag(klass, utc_offset, in_kwarg, local_ms)
    if !utc_offset.nil? && !in_kwarg.nil?
      ::Kernel.raise ::ArgumentError, 'timezone argument given as positional and keyword arguments'
    end

    spec = utc_offset.nil? ? in_kwarg : utc_offset
    return nil if spec.nil?

    %x{
      var tag = parse_zone_spec(#{spec}), found;

      if (tag !== nil && tag.grammar !== true) {
        return { t: tag.t, flag: tag.flag, zone: nil };
      }

      if (#{spec.respond_to?(:local_to_utc)}) {
        return { t: zone_offset_from_local(#{spec}, #{local_ms}), flag: false, zone: #{spec} };
      }

      // (a String that looks like an offset spelling answers the grammar
      // error; any other String goes through .find_timezone when the class
      // implements it - TimeWithFindTimezone's zone names reach a zone
      // object that way)
      if (#{spec}.$$is_string && tag !== nil && tag.grammar === true) {
        if (!/^(Z|UTC|[A-Z]|[+-]\d\d(:?\d\d(:?\d\d)?)?)$/.test(#{spec}) && $respond_to(#{klass}, '$find_timezone')) {
          found = #{klass}.$find_timezone(#{spec});
          if (found !== nil && found !== null && $respond_to(found, '$local_to_utc')) {
            return { t: zone_offset_from_local(found, #{local_ms}), flag: false, zone: found };
          }
          zone_type_error(found);
        }
        grammar_error(#{spec});
      }

      if (tag !== nil) grammar_error(#{spec});

      zone_type_error(#{spec});
    }
  end

  # @private
  # Reads Time.new("2020-12-25 00:56:17.123456+09:00") in the ISO-8601-like
  # grammar CRuby answers, as [year, mon, day, hour, min, sec, subsec
  # Rational or nil, offset text or nil], with the absent parts as nil. The
  # tail after the date/time part answers as the offset only in the shapes
  # CRuby accepts: one valid-shape token, or one *invalid* token (kept verbatim
  # so the caller raises the utc_offset grammar message on it); a valid token
  # followed by junk, or a rest with several words, is "can't parse". The
  # detailed part errors CRuby names ("missing min part", "year must be 4 or
  # more digits") are ones the specs accept "can't parse:" for.
  def self._parse_string(str, trunc)
    unless `str.$$is_string`
      ::Kernel.raise ::ArgumentError, "can't parse: #{str.inspect}"
    end

    m = /\A([+-]?)(\d{4,})(?:-(\d\d)(?:-(\d\d))?)?(?:[T\ ](\d\d):(\d\d):(\d\d)(?:\.(\d*))?)?(.*)\z/.match(str)
    raise ArgumentError, "can't parse: #{str.inspect}" unless m

    sign, year, mon, day, hh, mm, ss, frac, rest = m.captures
    year = -year.to_i if sign == '-'

    raise ArgumentError, "can't parse: #{str.inspect}" if frac == ''

    offset = nil
    if rest && !rest.empty?
      if (om = /\A\s*(Z|UTC|[A-Z]|[+-]\d\d(?::?\d\d(?::?\d\d)?)?)\z/.match(rest))
        offset = om[1]
      elsif (om = /\A\s*([^\s]+)(?:([^\s].*| .+))\z/.match(rest)) &&
            om[1] =~ /\A(Z|UTC|[A-Z]|[+-]\d\d(?::?\d\d(?::?\d\d)?)?)\z/
        raise ArgumentError, "can't parse: #{str.inspect}"
      elsif (om = /\A\s*([^\s]+)\z/.match(rest))
        offset = om[1]
      else
        raise ArgumentError, "can't parse: #{str.inspect}"
      end
    end

    if mon && hh.nil? && offset.nil?
      raise ArgumentError, 'no time information'
    end

    if mon
      raise ArgumentError, 'argument out of range' if mon.to_i < 1 || mon.to_i > 12
      month_index = mon.to_i - 1
      days = [31, 28 + (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 1 : 0),
              31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
      day ||= '01'
      raise ArgumentError, 'argument out of range' if day.to_i < 1 || day.to_i > days[month_index]
    end

    subsec = nil
    if frac
      raise ArgumentError, "can't parse: #{str.inspect}" if frac.empty?
      digits = trunc.nil? ? frac : frac[0, trunc]
      if digits && !digits.empty?
        subsec = Rational(digits.to_i, 10**digits.length)
        subsec = nil if subsec.zero?
      end
    end

    [year, mon && mon.to_i, day && day.to_i,
     hh && hh.to_i, mm && mm.to_i, ss && ss.to_i, subsec, offset]
  end

  def self.new(year = undefined, month = nil, day = nil, hour = nil, min = nil, sec = nil, utc_offset = nil, **kwargs)
    extra = kwargs.keys.reject { |k| k == :in || k == :precision }
    unless extra.empty?
      ::Kernel.raise ::ArgumentError, "unknown keyword: :#{extra.first}"
    end
    in_kwarg  = kwargs[:in]
    precision = kwargs[:precision]

    if `year === undefined`
      if `arguments.length === 0 && #{kwargs.empty?}`
        return `time_retag(time_tag(new Date(), null, false, nil, nil, false), #{self})`
      end

      %x{
        var ntag = #{_zone_tag(self, nil, in_kwarg, `local_now_ms()`)}, nres = new Date();
        if (ntag !== nil) {
          nres.$$timezone = ntag.t;
          nres.$$utc_flag = ntag.flag;
          if (ntag.zone !== undefined && ntag.zone !== nil) nres.$$zone = ntag.zone;
        }
        return time_retag(nres, #{self});
      }
    end

    if `year.$$is_string && #{[month, day, hour, min, sec, utc_offset].all?(&:nil?)}`
      # (the String parse form is CRuby's only for a lone String
      # argument - Time.new("2000", "08") is the numeric form instead)
      unless year.encoding.ascii_compatible?
        ::Kernel.raise ::ArgumentError, "time string should have ASCII compatible encoding"
      end

      # (no precision keyword means CRuby keeps at most 9 digits; a nil or
      # negative one keeps them all)
      trunc = 9
      if kwargs.key?(:precision)
        p_arg = kwargs[:precision]
        if p_arg.nil?
          trunc = nil
        else
          unless p_arg.is_a?(::Integer)
            unless p_arg.respond_to?(:to_int)
              ::Kernel.raise ::TypeError, "no implicit conversion of #{p_arg.class} into Integer"
            end
            p_arg = p_arg.to_int
            unless p_arg.is_a?(::Integer)
              ::Kernel.raise ::TypeError, "can't convert #{p_arg.class} to Integer"
            end
          end
          trunc = p_arg.negative? ? nil : p_arg
        end
      end

      parts = _parse_string(year, trunc)
      y, mo, d, h, mi, s, subsec_r, offset_text = *parts
      spec  = offset_text.nil? ? in_kwarg : offset_text

      if h.nil?
        %x{
          var mo0 = (mo === nil) ? 0 : mo - 1,
              dd  = (d === nil) ? 1 : d;
          var ytag = #{_zone_tag(self, nil, spec, `Date.UTC(y, mo0, dd)`)};
          if (ytag !== nil) {
            var yutc = new Date(Date.UTC(y, mo0, dd));
            if (y >= 0 && y <= 99) yutc.setUTCFullYear(y, yutc.getUTCMonth(), yutc.getUTCDate());
            var yres = new Date(yutc.getTime() - ytag.t * 1000);
            if (isNaN(yres.getTime())) date_range_error();
            return time_retag(time_tag(yres, ytag.t, ytag.flag, ytag.zone, nil, true), #{self});
          }
          var ylocal = new Date(y, mo0, dd);
          if (y >= 0 && y <= 99) ylocal.setFullYear(y, ylocal.getMonth(), ylocal.getDate());
          if (isNaN(ylocal.getTime())) date_range_error();
          return time_retag(time_tag(ylocal, null, false, nil, nil, true), #{self});
        }
      end

      %x{
        var sargs = time_params(y, mo, d, h, mi, s);

        var sutc = new Date(Date.UTC(sargs[0], sargs[1], sargs[2], sargs[3], sargs[4], sargs[5]));
        if (sargs[0] >= 0 && sargs[0] <= 99) sutc.setUTCFullYear(sargs[0], sutc.getUTCMonth(), sutc.getUTCDate());

        var stag = #{_zone_tag(self, nil, spec, `sutc.getTime()`)};

        var smore = 0;
        if (subsec_r !== nil) {
          var scm = #{_carry_ms(`subsec_r`)};
          smore = scm[0];
          subsec_r = scm[1];
        }

        var sres;
        if (stag !== nil) {
          sres = new Date(sutc.getTime() - stag.t * 1000 + smore);
          if (isNaN(sres.getTime())) date_range_error();
          return time_retag(time_tag(sres, stag.t, stag.flag, stag.zone, subsec_r, true), #{self});
        }
        sres = new Date(sargs[0], sargs[1], sargs[2], sargs[3], sargs[4], sargs[5], smore);
        if (sargs[0] >= 0 && sargs[0] <= 99) sres.setFullYear(sargs[0], sres.getMonth(), sres.getDate());
        if (isNaN(sres.getTime())) date_range_error();
        return time_retag(time_tag(sres, null, false, nil, subsec_r, true), #{self});
      }
    end

    %x{
      var args = time_params(year, month, day, hour, min, sec);
      year  = args[0];
      month = args[1];
      day   = args[2];
      hour  = args[3];
      min   = args[4];

      // (the Date constructors take numbers: a boxed Rational second - a
      // Ruby Rational is a JS object - would poison them with NaN, so the
      // whole seconds are split out first; Date.UTC and carry use them)
      var sec_parts = #{_split_exact(`args[5]`)};
      var sec_whole = sec_parts[0], sec_frac = sec_parts[1], exact = sec_parts[2];
      var extra_ms  = 0;
      if (sec_frac !== nil) {
        var cm = #{_carry_ms(`sec_frac`)};
        extra_ms = cm[0];
        sec_frac = cm[1];
      }

      var utc_date = new Date(Date.UTC(year, month, day, hour, min, sec_whole));
      if (year >= 0 && year <= 99) utc_date.setUTCFullYear(year, utc_date.getUTCMonth(), utc_date.getUTCDate());

      var tag = #{_zone_tag(self, utc_offset, in_kwarg, `utc_date.getTime()`)};

      var result;
      if (tag === nil) {
        result = new Date(year, month, day, hour, min, sec_whole, extra_ms);
        if (year >= 0 && year <= 99) {
          result.setFullYear(year, result.getMonth(), result.getDate());
        }
        if (isNaN(result.getTime())) date_range_error();
        return time_retag(time_tag(result, null, false, nil, sec_frac, exact), #{self});
      }

      result = new Date(utc_date.getTime() - tag.t * 1000 + extra_ms);
      return time_retag(time_tag(result, tag.t, tag.flag, tag.zone === undefined ? nil : tag.zone, sec_frac, exact), #{self});
    }
  end

  def self.local(year = nil, month = nil, day = nil, hour = nil, min = nil, sec = nil, usec = nil, _d1 = nil, _d2 = nil, _d3 = nil)
    # The _dummy args are there only because the MRI version accepts up to 10 arguments;
    # in that mktime form the 7th-10th are wday, yday, isdst and usec, and CRuby takes
    # no sub-second from them (its own usec branch reads none past the sixth).
    %x{
      var args, result;

      if (arguments.length === 10) {
        args  = $slice(arguments);
        year  = args[5];
        month = args[4];
        day   = args[3];
        hour  = args[2];
        min   = args[1];
        sec   = args[0];
        usec  = nil;
      }

      args  = time_params(year, month, day, hour, min, sec);
      year  = args[0];
      month = args[1];
      day   = args[2];
      hour  = args[3];
      min   = args[4];
      sec   = args[5];

      var parts = #{_split_usecs(`sec`, `usec`)};
      if (parts === "range") #{::Kernel.raise ::ArgumentError, "subsecx out of range"};

      var extra_ms = 0, subsec = parts[1];
      if (subsec !== nil) {
        var cm = #{::Time._carry_ms(`subsec`)};
        extra_ms = cm[0];
        subsec   = cm[1];
      }

      result = new Date(year, month, day, hour, min, parts[0], extra_ms);
      if (year >= 0 && year <= 99) {
        result.setFullYear(year, result.getMonth(), result.getDate());
      }
      return time_retag(time_tag(result, null, false, nil, subsec, parts[2]), #{self});
    }
  end

  def self.gm(year = nil, month = nil, day = nil, hour = nil, min = nil, sec = nil, usec = nil, _d1 = nil, _d2 = nil, _d3 = nil)
    # (see .local for the 10-argument mktime form)
    %x{
      var args, result;

      if (arguments.length === 10) {
        args  = $slice(arguments);
        year  = args[5];
        month = args[4];
        day   = args[3];
        hour  = args[2];
        min   = args[1];
        sec   = args[0];
        usec  = nil;
      }

      args  = time_params(year, month, day, hour, min, sec);
      year  = args[0];
      month = args[1];
      day   = args[2];
      hour  = args[3];
      min   = args[4];
      sec   = args[5];

      var parts = #{_split_usecs(`sec`, `usec`)};
      if (parts === "range") #{::Kernel.raise ::ArgumentError, "subsecx out of range"};

      var extra_ms = 0, subsec = parts[1];
      if (subsec !== nil) {
        var cm = #{::Time._carry_ms(`subsec`)};
        extra_ms = cm[0];
        subsec   = cm[1];
      }

      result = new Date(Date.UTC(year, month, day, hour, min, parts[0], extra_ms));
      if (year >= 0 && year <= 99) {
        result.setUTCFullYear(year, result.getUTCMonth(), result.getUTCDate());
      }
      return time_retag(time_tag(result, 0, true, nil, subsec, parts[2]), #{self});
    }
  end

  def self.now(**kwargs)
    extra = kwargs.keys.reject { |k| k == :in }
    unless extra.empty?
      ::Kernel.raise ::ArgumentError, "unknown keyword: :#{extra.first}"
    end
    spec = kwargs[:in]

    %x{
      var now = Date.now(), tag;

      if (#{spec.nil?}) return time_retag(time_tag(new Date(now), nil, false, nil, nil, false), #{self});

      tag = parse_zone_spec(#{spec});
      if (tag === nil) {
        tag = { t: zone_offset_from_utc(#{spec}, now), flag: false, zone: #{spec} };
      } else if (tag.grammar === true) {
        grammar_error(#{spec});
      } else {
        tag = { t: tag.t, flag: tag.flag, zone: nil };
      }

      return time_retag(time_tag(new Date(now), tag.t, tag.flag, tag.zone, nil, false), #{self});
    }
  end

  def +(other)
    if ::Time === other
      ::Kernel.raise ::TypeError, 'time + time?'
    end

    %x{
      if (!other.$$is_number && !Opal.is_a(other, #{::Rational})) {
        other = $coerce_to_or_raise(other, Opal.Integer, "to_int");
      }

      var parts  = #{::Time._split_exact(`other`)};
      var whole  = parts[0], subsec = parts[1], exact = parts[2];
      var had_fr = subsec !== nil;

      var result = new Date(self.getTime() + whole * 1000);
      time_copy_tag(result, self);
      if (exact) result.$$exact = true;

      if (had_fr) {
        var sub = (self.$$subsec === undefined || self.$$subsec === null) ? nil : self.$$subsec;
        var total    = (sub === nil) ? subsec : subsec['$+'](sub);
        var ms_total = total['$*'](1000);
        var carry    = ms_total.$floor();
        if (carry !== 0) result.setTime(result.getTime() + carry);
        subsec = ms_total['$-'](carry)['$/'](1000);
        if (subsec['$=='](0)) subsec = nil;
        if (subsec !== nil) result.$$subsec = subsec;
        else { delete result.$$subsec; delete result.$$exact; }
      }

      // (CRuby 4.0 answers a plain Time from + and -, not a subclass copy)
      return result;
    }
  end

  def -(other)
    if ::Time === other
      # (CRuby's time difference answers a Float: the exact subsec model
      # behind it feeds the *comparisons*, not the difference)
      ms = `self.getTime() - other.getTime()`
      diff = ms / 1000
      diff += _subsec.to_f unless _subsec.nil?
      diff -= other._subsec.to_f unless other._subsec.nil?
      return diff
    end

    %x{
      if (!other.$$is_number && !Opal.is_a(other, #{::Rational})) {
        other = $coerce_to_or_raise(other, Opal.Integer, "to_int");
      }

      var parts  = #{::Time._split_exact(`other`)};
      var whole  = parts[0], subsec = parts[1], exact = parts[2];
      var had_fr = subsec !== nil;

      var result = new Date(self.getTime() - whole * 1000);
      time_copy_tag(result, self);
      if (exact) result.$$exact = true;

      if (had_fr) {
        var sub = (self.$$subsec === undefined || self.$$subsec === null) ? nil : self.$$subsec;
        var total    = (sub === nil) ? subsec['$-@']() : sub['$-'](subsec);
        var ms_total = total['$*'](1000);
        var carry    = ms_total.$floor();
        if (carry !== 0) result.setTime(result.getTime() + carry);
        subsec = ms_total['$-'](carry)['$/'](1000);
        if (subsec['$=='](0)) subsec = nil;
        if (subsec !== nil) result.$$subsec = subsec;
        else { delete result.$$subsec; delete result.$$exact; }
      }

      return result;
    }
  end

  def <=>(other)
    if ::Time === other
      to_r <=> other.to_r
    else
      r = other <=> self
      if r.nil?
        nil
      elsif r > 0
        -1
      elsif r < 0
        1
      else
        0
      end
    end
  end

  def ==(other)
    ::Time === other && to_r == other.to_r
  end

  def asctime
    strftime '%a %b %e %H:%M:%S %Y'
  end

  [
    [:year, 'getFullYear', 'getUTCFullYear'],
    [:mon, 'getMonth', 'getUTCMonth', 1],
    [:wday, 'getDay', 'getUTCDay'],
    [:day, 'getDate', 'getUTCDate'],
    [:hour, 'getHours', 'getUTCHours'],
    [:min, 'getMinutes', 'getUTCMinutes'],
    [:sec, 'getSeconds', 'getUTCSeconds'],
  ].each do |method, getter, utcgetter, difference = 0|
    define_method method do
      %x{
        return difference + ((self.$$timezone != null) ?
          (new Date(self.getTime() + self.$$timezone * 1000))[utcgetter]() :
          self[getter]())
      }
    end
  end

  def yday
    # http://javascript.about.com/library/bldayyear.htm
    # also see moment.js implementation: http://git.io/vCKNE

    %x{
      // Time.new(year) is new Date(year, 0, 1) and Time.new(year, month, day)
      // is new Date(year, month - 1, day) (see self.new), so the two midnights
      // are built directly instead of through two Time objects
      const year = self.$year(),
          start_of_year = new Date(year, 0, 1),
          start_of_day = new Date(year, self.$month() - 1, self.$day());

      if (year < 100) {
        start_of_year.setFullYear(year);
        start_of_day.setFullYear(year);
      }

      return Math.round((parseInt(start_of_day.getTime() / 1000, 10) -
        parseInt(start_of_year.getTime() / 1000, 10)) / 86400) + 1;
    }
  end

  def isdst
    %x{
      // a fixed offset or a timezone object zone never has daylight saving of
      // its own; CRuby answers false for these and for UTC
      if (self.$$timezone != null) return false;

      var jan = new Date(self.getFullYear(), 0, 1),
          jul = new Date(self.getFullYear(), 6, 1);
      return self.getTimezoneOffset() < Math.max(jan.getTimezoneOffset(), jul.getTimezoneOffset());
    }
  end

  def dup
    copy = `new Date(self.getTime())`

    `time_copy_tag(copy, self)`
    # the subclass tag rides before initialize_dup: CRuby allocates the copy
    # with the receiver's class, and Kernel#initialize_copy refuses a copy of
    # another class (Time.dup makes a bridged subclass, whose instance must
    # already answer that class when the copy hook runs)
    `time_retag(copy, self.$class())`
    copy.copy_instance_variables(self)
    copy.initialize_dup(self)

    copy
  end

  def eql?(other)
    other.is_a?(::Time) && (self <=> other).zero?
  end

  [
    [:sunday?, 0],
    [:monday?, 1],
    [:tuesday?, 2],
    [:wednesday?, 3],
    [:thursday?, 4],
    [:friday?, 5],
    [:saturday?, 6]
  ].each do |method, weekday|
    define_method method do
      `#{wday} === weekday`
    end
  end

  def hash
    [::Time, `self.getTime()`].hash
  end

  def inspect
    str  = `#{strftime('%Y-%m-%d %H:%M:%S')}`
    frac = _inspect_fraction
    str += frac unless frac.nil?
    str = if utc?
            "#{str} UTC"
          else
            "#{str} #{strftime('%z')}"
          end
    `Opal.str(str, Opal.Encoding.US_ASCII)`
  end

  # no succ/successor: modern CRuby's Time does not respond to either
  # (Time ranges are not iterable), so these are intentionally absent

  # @private
  # The milliseconds of the running second, floored for pre-epoch times.
  def _ms_frac
    `(() => { var m = self.getTime() % 1000; return m < 0 ? m + 1000 : m; })()`
  end

  # @private
  # The exact Rational sub-second [0, 0.001) beyond the Date ms, or nil.
  def _subsec
    `self.$$subsec === undefined || self.$$subsec === null ? nil : self.$$subsec`
  end

  # @private
  # The first w digits of the fraction of the running second, exact through
  # BigInt over the Rational; an ms-only fraction answers the padded ms.
  def _frac_digits(w)
    ms  = _ms_frac
    sub = _subsec
    if sub.nil?
      return (ms.zero? ? '000' : ms.to_s.rjust(3, '0'))[0, w].ljust(w, '0')
    end
    %x{
      var num = #{sub.numerator}, den = #{sub.denominator};
      var v = (BigInt(#{ms}) * BigInt(den) + 1000n * BigInt(num)) * 10n ** BigInt(#{w}) / (1000n * BigInt(den));
      return v.toString().padStart(#{w}, '0').slice(0, #{w});
    }
  end

  # @private
  # How #inspect shows the sub-second: a fraction exact at nanosecond scale
  # keeps CRuby's dotted digits (the 9-digit ns field, trailing zeros cut),
  # anything finer answers the " num/den" form (Time.at(0.1) inspects as
  # " 3602879701896397/36028797018963968" in CRuby).
  def _inspect_fraction
    ms  = _ms_frac
    sub = _subsec
    return nil if ms.zero? && sub.nil?
    r = sub.nil? ? Rational(ms, 1000) : Rational(ms, 1000) + sub
    return nil if r.zero?
    d  = r.denominator
    n2 = 0
    n5 = 0
    while d % 2 == 0
      d /= 2
      n2 += 1
    end
    while d % 5 == 0
      d /= 5
      n5 += 1
    end
    if d == 1 && [n2, n5].max <= 9
      digits = `((BigInt(#{r.numerator}) * 10n ** 9n) / BigInt(#{r.denominator})).toString().padStart(9, '0')`
      digits = digits.sub(/0+\z/, '')
      ".#{digits}"
    else
      " #{r.numerator}/#{r.denominator}"
    end
  end

  def nsec
    _frac_digits(9).to_i
  end

  def usec
    _frac_digits(6).to_i
  end

  def subsec
    ms  = _ms_frac
    sub = _subsec
    return 0 if ms.zero? && sub.nil?
    r = ms.zero? ? Rational(0, 1) : Rational(ms, 1000)
    r += sub unless sub.nil?
    return r.to_i if r.denominator == 1
    r
  end

  def zone
    %x{
      if (self.$$zone !== undefined && self.$$zone !== null) return self.$$zone;
      if (self.$$utc_flag) return "UTC";
      else if (self.$$timezone != null) return nil;

      var string = self.toString(),
          result;

      if (string.indexOf('(') == -1) {
        result = string.match(/[A-Z]{3,4}/)[0];
      }
      else {
        result = string.match(/\((.+)\)(?:\s|$)/)[1]
      }

      if (result == "GMT" && /(GMT\W*\d{4})/.test(string)) {
        result = RegExp.$1;
      }

      // (zone names are ASCII spellings)
      return Opal.str(result, Opal.Encoding.US_ASCII);
    }
  end

  def getgm
    %x{
      var result = new Date(self.getTime());
      time_copy_tag(result, self);
      result.$$timezone = 0;
      result.$$utc_flag = true;
      delete result.$$zone;
      return time_retag(result, self.$class());
    }
  end

  def gmtime
    %x{
      if (self.$$timezone !== 0 || !self.$$utc_flag) {
        $deny_frozen_access(self);
        self.$$timezone = 0;
        self.$$utc_flag = true;
        delete self.$$zone;
      }
      return self;
    }
  end

  def gmt?
    `self.$$utc_flag === true`
  end

  def gmt_offset
    # (a timezone object answers through its offset at this instant)
    %x{
      if (self.$$zone !== undefined && self.$$zone !== null) {
        var v = zone_offset_at(self);
        return Math.round(v * 1000) / 1000 + 0;
      }
      return (self.$$timezone != null) ? self.$$timezone + 0 : -self.getTimezoneOffset() * 60 + 0;
    }
  end

  def getlocal(utc_offset = nil, **kwargs)
    %x{
      var tag = #{_local_tag(utc_offset, kwargs)},
          result = new Date(self.getTime());

      time_copy_tag(result, self);

      if (tag === nil) {
        result.$$timezone = null;
        result.$$utc_flag = false;
        delete result.$$zone;
      } else {
        result.$$timezone = tag.t;
        result.$$utc_flag = tag.flag;
        if (tag.zone !== undefined && tag.zone !== nil) result.$$zone = tag.zone;
        else delete result.$$zone;
      }

      return time_retag(result, self.$class());
    }
  end

  def localtime(utc_offset = nil, **kwargs)
    %x{
      var tag = #{_local_tag(utc_offset, kwargs)};

      if (tag === nil) {
        if (self.$$timezone !== null) {
          $deny_frozen_access(self);
          self.$$timezone = null;
          self.$$utc_flag = false;
          delete self.$$zone;
        }
        return self;
      }

      var same = self.$$timezone === tag.t && !!self.$$utc_flag === !!tag.flag;
      if (same && tag.zone !== undefined && tag.zone !== nil) same = self.$$zone === tag.zone;

      if (same) return self;

      $deny_frozen_access(self);
      self.$$timezone = tag.t;
      self.$$utc_flag = tag.flag;
      if (tag.zone !== undefined && tag.zone !== nil) self.$$zone = tag.zone;
      else delete self.$$zone;
      return self;
    }
  end

  # @private
  # Resolves the localtime/getlocal argument: nil answering host local, a
  # String/number offset grammar tag, or a timezone object tag computed with
  # #utc_to_local over this instant (through .find_timezone for zone names of
  # classes that implement it, as Time.new does for its argument).
  def _local_tag(utc_offset, kwargs)
    extra = kwargs.keys.reject { |k| k == :in }
    unless extra.empty?
      ::Kernel.raise ::ArgumentError, "unknown keyword: :#{extra.first}"
    end

    in_kwarg = kwargs[:in]
    if !utc_offset.nil? && !in_kwarg.nil?
      ::Kernel.raise ::ArgumentError, 'timezone argument given as positional and keyword arguments'
    end

    spec = utc_offset.nil? ? in_kwarg : utc_offset
    return nil if spec.nil?

    %x{
      var tag = parse_zone_spec(#{spec}), found;

      if (tag !== nil && tag.grammar !== true) return tag;

      if (#{spec.respond_to?(:utc_to_local)}) {
        return { t: zone_offset_from_utc(#{spec}, self.getTime()), flag: false, zone: #{spec} };
      }

      // (a String in offset spelling shape answers the grammar error; any
      // other String goes through .find_timezone when the class has it)
      if (#{spec}.$$is_string && tag !== nil && tag.grammar === true) {
        if (!/^(Z|UTC|[A-Z]|[+-]\d\d(:?\d\d(:?\d\d)?)?)$/.test(#{spec}) && $respond_to(self.$class(), '$find_timezone')) {
          found = self.$class().$find_timezone(#{spec});
          if (found !== nil && found !== null && $respond_to(found, '$utc_to_local')) {
            return { t: zone_offset_from_utc(found, self.getTime()), flag: false, zone: found };
          }
          zone_type_error(found);
        }
        grammar_error(#{spec});
      }

      if (tag !== nil) grammar_error(#{spec});

      zone_type_error(#{spec});
    }
  end

  def deconstruct_keys(keys)
    return {
      year: year, month: month, day: day, yday: yday, wday: wday,
      hour: hour, min: min, sec: sec, subsec: subsec,
      dst: isdst, zone: zone
    } if keys.nil?

    unless keys.is_a?(::Array)
      name = if keys.is_a?(::Integer) then 'Integer'
             elsif keys.is_a?(::Float) then 'Float'
             else keys.class
             end
      ::Kernel.raise ::TypeError, "wrong argument type #{name} (expected Array or nil)"
    end

    out = {}
    keys.each do |key|
      case key
      when 'year'   then out[:year]   = year
      when 'month'  then out[:month]  = month
      when 'day'    then out[:day]    = day
      when 'yday'   then out[:yday]   = yday
      when 'wday'   then out[:wday]   = wday
      when 'hour'   then out[:hour]   = hour
      when 'min'    then out[:min]    = min
      when 'sec'    then out[:sec]    = sec
      when 'subsec' then out[:subsec] = subsec
      when 'dst'    then out[:dst]    = isdst
      when 'zone'   then out[:zone]   = zone
      end
    end
    out
  end

  def round(ndigits = 0)
    _round_to(0, ndigits)
  end

  def ceil(ndigits = 0)
    _round_to(1, ndigits)
  end

  def floor(ndigits = 0)
    _round_to(2, ndigits)
  end

  # @private
  # mode 0 rounds half up (CRuby's Time#round: Time.at(-1.5).round is -1),
  # mode 1 ceils and mode 2 floors the fraction at 10**-ndigits places; the
  # whole seconds stay a plain Integer so the work never leaves the exact
  # small-number range the Rational subsec allows.
  def _round_to(mode, ndigits)
    raise ArgumentError, 'negative ndigits given' if ndigits.negative?

    i = `Math.floor(self.getTime() / 1000)`
    f = _ms_frac
    sub = _subsec
    frac = f.zero? ? Rational(0, 1) : Rational(f, 1000)
    frac += sub unless sub.nil?

    scale = 10**ndigits
    scaled = frac * scale

    k =
      case mode
      when 0 then (scaled + Rational(1, 2)).floor
      when 1 then scaled.ceil
      else        scaled.floor
      end

    qi = k.div(scale)
    rem = k - qi * scale

    _copy_shaped(i + qi, rem.zero? ? nil : Rational(rem, scale))
  end

  # @private
  # Builds a Time at the whole-seconds instant with the Rational sub-second,
  # keeping this time's zone tag and class, for round/ceil/floor.
  def _copy_shaped(sec_i, subsec)
    extra = 0
    rest  = nil
    if subsec
      extra, rest = ::Time._carry_ms(subsec)
    end

    %x{
      var result = new Date(#{sec_i} * 1000 + #{extra});
      time_copy_tag(result, self);
      delete result.$$subsec;
      delete result.$$exact;
      if (#{rest} !== nil) {
        result.$$subsec = #{rest};
        result.$$exact  = true;
      }
      // (CRuby's round/ceil/floor answer a plain Time, not a subclass copy)
      return result;
    }
  end

  def strftime(format)
    %x{
      return format.replace(/%([\-_#^0]*)(\d+)?(:{0,2})([EO]*)(.)/g, function(full, flags, width, colon_flags, _, conv) {
        var result = "", jd, c, s,
            zero   = flags.indexOf('0') !== -1,
            pad    = flags.indexOf('-') === -1,
            blank  = flags.indexOf('_') !== -1,
            upcase = flags.indexOf('^') !== -1,
            invert = flags.indexOf('#') !== -1,
            colons = colon_flags.length;

        width = parseInt(width, 10);

        if (zero && blank) {
          if (flags.indexOf('0') < flags.indexOf('_')) {
            zero = false;
          }
          else {
            blank = false;
          }
        }

        switch (conv) {
          case 'Y':
            result += #{year};
            break;

          case 'C':
            zero    = !blank;
            result += Math.round(#{year} / 100);
            break;

          case 'y':
            zero    = !blank;
            result += (#{year} % 100);
            break;

          case 'm':
            zero    = !blank;
            result += #{mon};
            break;

          case 'B':
            result += long_months[#{mon} - 1];
            break;

          case 'b':
          case 'h':
            blank   = !zero;
            result += short_months[#{mon} - 1];
            break;

          case 'd':
            zero    = !blank
            result += #{day};
            break;

          case 'e':
            blank   = !zero
            result += #{day};
            break;

          case 'j':
            zero    = !blank;
            width   = isNaN(width) ? 3 : width;
            result += #{yday};
            break;

          case 'H':
            zero    = !blank;
            result += #{hour};
            break;

          case 'k':
            blank   = !zero;
            result += #{hour};
            break;

          case 'I':
            zero    = !blank;
            result += (#{hour} % 12 || 12);
            break;

          case 'l':
            blank   = !zero;
            result += (#{hour} % 12 || 12);
            break;

          case 'P':
            result += (#{hour} >= 12 ? "pm" : "am");
            break;

          case 'p':
            result += (#{hour} >= 12 ? "PM" : "AM");
            break;

          case 'M':
            zero    = !blank;
            result += #{min};
            break;

          case 'S':
            zero    = !blank;
            result += #{sec}
            break;

          case 'L':
            zero    = !blank;
            width   = isNaN(width) ? 3 : width;
            result += #{_frac_digits(3)};
            break;

          case 'N':
            width   = isNaN(width) ? 9 : width;
            if (width > 9) {
              result += #{_frac_digits(15)}.slice(0, width);
            } else {
              result += #{_frac_digits(9)}.slice(0, width);
            }
            return result;

          case 'z':
            // CRuby's z field: sign, zero-padded hours, minutes and with the
            // : flags the seconds; the - flag answers "-" for a zero offset
            // (RFC 3339's unknown local UTC). A width zero-fills the hours to
            // fill the field, and the _ flag answers unpadded hours taken to
            // the width with blanks: %-10z "-000000000", %-010:z "-000000:00",
            // %-_10z "      -000", %-_10:z "     -0:00".
            {
            var off     = Math.round(#{_offset_seconds}),
                minus   = flags.indexOf('-') !== -1,
                hours   = Math.floor(Math.abs(off) / 3600),
                minutes = Math.floor(Math.abs(off) / 60) % 60,
                seconds = Math.abs(off) % 60,
                sgn     = (off < 0 || (off === 0 && minus)) ? "-" : "+",
                h_str, body, field;

            function mm_ss() {
              var mm = "";
              if (colons > 0) mm += ":";
              mm += (minutes < 10 ? "0" : "") + minutes;
              if (colons > 1) mm += ":" + (seconds < 10 ? "0" : "") + seconds;
              return mm;
            }

            if (!isNaN(width)) {
              if (blank) {
                h_str = String(hours);
                body  = h_str + mm_ss();
                field = sgn + body;
                while (field.length < width) field = " " + field;
                return field;
              }
              var h_w = width - 1 - (colons > 0 ? 1 : 0) - 2 - (colons > 1 ? 3 : 0);
              h_str = String(hours);
              while (h_str.length < h_w) h_str = "0" + h_str;
              body = h_str + mm_ss();
              return sgn + body;
            }

            // (no width and no _ flag: the plain zero-padded form; the _ flag
            // alone answers an unpadded hour)
            h_str = blank ? String(hours) : (hours < 10 ? "0" : "") + hours;
            body  = h_str + mm_ss();
            return sgn + body;
            }

          case 'Z':
            var zone_name = #{_zone_display};
            result += (zone_name === nil || zone_name === undefined) ? "" : String(zone_name);
            break;

          case 'A':
            result += days_of_week[#{wday}];
            break;

          case 'a':
            result += short_days[#{wday}];
            break;

          case 'u':
            result += (#{wday} === 0 ? 7 : #{wday});
            break;

          case 'w':
            result += #{wday};
            break;

          case 'U':
            zero    = !blank;
            result += Math.floor((#{yday} - 1 + 7 - #{wday}) / 7);
            break;

          case 'W':
            zero    = !blank;
            result += Math.floor((#{yday} - 1 + 7 - ((#{wday} + 6) % 7)) / 7);
            break;

          case 'V':
            result += #{cweek_cyear[0].to_s.rjust(2, '0')};
            break;

          case 'G':
            zero  = !blank;
            width = isNaN(width) ? 4 : width;
            result += #{cweek_cyear[1]};
            break;

          case 'g':
            zero    = !blank;
            width   = isNaN(width) ? 2 : width;
            result += (#{cweek_cyear[1]} % 100);
            break;

          case 's':
            result += #{to_i};
            break;

          case 'n':
            result += "\n";
            break;

          case 't':
            result += "\t";
            break;

          case '%':
            result += "%";
            break;

          case 'c':
            result += #{strftime('%a %b %e %T %Y')};
            break;

          case 'D':
          case 'x':
            result += #{strftime('%m/%d/%y')};
            break;

          case 'F':
            result += #{strftime('%Y-%m-%d')};
            break;

          case 'v':
            result += #{strftime('%e-%^b-%4Y')};
            break;

          case 'r':
            result += #{strftime('%I:%M:%S %p')};
            break;

          case 'R':
            result += #{strftime('%H:%M')};
            break;

          case 'T':
          case 'X':
            result += #{strftime('%H:%M:%S')};
            break;

          // Non-standard: JIS X 0301 date format
          case 'J':
            jd = #{to_date.jd};
            if (jd < 2405160) {
              result += #{strftime('%Y-%m-%d')};
              break;
            }
            else if (jd < 2419614)
              c = 'M', s = 1867;
            else if (jd < 2424875)
              c = 'T', s = 1911;
            else if (jd < 2447535)
              c = 'S', s = 1925;
            else if (jd < 2458605)
              c = 'H', s = 1988;
            else
              c = 'R', s = 2018;

            result += #{format '%c%02d', `c`, year - `s`};
            result += #{strftime('-%m-%d')};
            break;

          default:
            return full;
        }

        if (upcase) {
          result = result.toUpperCase();
        }

        if (invert) {
          result = result.replace(/[A-Z]/, function(c) { c.toLowerCase() }).
                          replace(/[a-z]/, function(c) { c.toUpperCase() });
        }

        if (pad && (zero || blank)) {
          result = #{`result`.rjust(`isNaN(width) ? 2 : width`, `blank ? " " : "0"`)};
        }

        return result;
      });
    }
  end

  # @private
  # This time's UTC offset in seconds, resolving a timezone object tag.
  def _offset_seconds
    %x{
      if (self.$$zone !== undefined && self.$$zone !== null) return zone_offset_at(self);
      return (self.$$timezone != null) ? self.$$timezone : -self.getTimezoneOffset() * 60;
    }
  end

  # @private
  # What %Z shows: a timezone object's #abbr over this time, its #name as a
  # last string way, and the plain zone() spelling otherwise.
  def _zone_display
    z = `self.$$zone === undefined ? nil : self.$$zone`
    unless z.nil?
      return z.abbr(self).to_s if z.respond_to?(:abbr)
      return z.name.to_s if z.respond_to?(:name)
      return nil
    end
    zone
  end

  def to_a
    [sec, min, hour, day, month, year, wday, yday, isdst, zone]
  end

  def to_f
    sub = _subsec
    if sub.nil?
      `self.getTime() / 1000`
    else
      `self.getTime() / 1000 + #{sub}.$to_f()`
    end
  end

  def to_i
    `Math.floor(self.getTime() / 1000)`
  end

  def to_r
    sub = _subsec
    r = Rational(`self.getTime()`, 1000)
    sub.nil? ? r : r + sub
  end

  def cweek_cyear
    jan01 = ::Time.new(year, 1, 1)
    jan01_wday = jan01.wday
    year = self.year
    if jan01_wday <= 4 && jan01_wday != 0
      # Jan 01 is in the first week of the year
      offset = jan01_wday - 1
    else
      # Jan 01 is in the last week of the previous year
      offset = jan01_wday - 7 - 1
      offset = -1 if offset == -8 # Adjust if Jan 01 is a Sunday
    end

    total = yday + offset
    week = `Math.ceil(total / 7)`

    if week <= 0
      # Get the last week of the previous year
      return ::Time.new(self.year - 1, 12, 31).cweek_cyear
    elsif week == 53
      # Find out whether this is actually week 53 or already week 01 of the following year
      dec31 = ::Time.new(self.year, 12, 31)
      dec31_wday = dec31.wday
      if dec31_wday <= 3 && dec31_wday != 0
        week = 1
        year += 1
      end
    end

    [week, year]
  end

  # ISO-8601 form: "1985-04-12T23:20:50Z", with N > 0 the N digits of the
  # sub-second. (Core since CRuby 3.4; the class-side parsers live in
  # stdlib/time.rb.)
  def iso8601(precision = 0)
    precision = precision.to_int unless ::Integer === precision
    raise ::ArgumentError, 'negative argument' if precision.negative?

    y = year
    y = y.negative? ? "-#{y.abs.to_s.rjust(4, '0')}" : y.to_s.rjust(4, '0')

    str = format('%s-%02d-%02dT%02d:%02d:%02d', y, mon, mday, hour, min, sec)

    if precision > 0
      str += '.' + _frac_digits(9)[0, precision].ljust(precision, '0')
    end

    off = ::Integer === (_o = _offset_seconds) ? _o : _o.round

    return str + 'Z' if utc?

    sign = off.negative? ? '-' : '+'
    a    = off.abs
    hh   = a.div(3600)
    mm   = (a - hh * 3600).div(60)
    ss   = a - hh * 3600 - mm * 60
    str += format('%s%02d:%02d', sign, hh, mm)
    str += format(':%02d', ss) unless ss.zero?
    str
  end

  # CRuby 3.4 made this a plain alias of iso8601.
  alias xmlschema iso8601

  # (CRuby 4.0's to_s never spells the subsecond part - inspect does)
  def to_s
    str = `#{strftime('%Y-%m-%d %H:%M:%S')}`
    str = if utc?
            "#{str} UTC"
          else
            "#{str} #{strftime('%z')}"
          end
    `Opal.str(str, Opal.Encoding.US_ASCII)`
  end

  # The legacy CRuby marshal string (user-defined Time): the 8-byte two
  # int32 form - the year-mode pack when the year fits 1900..2923, the old
  # UNIX timestamp form otherwise. A timezone object (or String zone) adds
  # Opal's name part so the zone spelling round trips; #name of the zone
  # object is what feeds it, and CRuby raises NoMethodError for a zone
  # without one.
  # (a plain def: the private keyword is not available to this file at
  # load time - corelib/unsupported defines it later - so the marshal
  # protocol reaches it through #send)
  def _dump(_limit = nil)
    # (a zone object or String zone names the dump; a non-zero fixed offset
    # gets the host zone spelling - CRuby carries the zone and offset
    # through the dump and a reload must keep them; an empty name reads the
    # host spelling back at load time)
    zname =
      if `self.$$zone !== undefined && self.$$zone !== null`
        z = `self.$$zone`
        z = z.name unless `z.$$is_string`
        z
      elsif !(utc? || utc_offset == 0)
        host = zone
        host.nil? ? '' : host
      end

    usec  = self.usec
    epoch = to_i

    body =
      if year >= 1900 && year <= 2923
        h = 0x80000000 |
            (utc? ? (1 << 30) : 0) |
            ((year - 1900) << 14) | ((mon - 1) << 10) | (mday << 5) | (hour & 0x1F)
        l = (min << 26) | (sec << 20) | usec
        %x{ put_u32le(h) + put_u32le(l) }
      else
        %x{ put_u32le(epoch) + put_u32le(usec) }
      end

    unless zname.nil?
      # Opal's zone-name part: [size][name][epoch int32][utc_offset int32];
      # it keeps the zone spelling (a String or a zone object's #name) alive
      # across the round trip - .find_timezone rebuilds an object when the
      # loading class implements it.
      off  = utc_offset.to_i
      body = %x{ String.fromCharCode(String(zname).length) + String(zname) + put_u32le(epoch) + put_u32le(off) }
    end

    # (CRuby's Time#_dump answers a String carrying the Time's own instance
    # variables so the writer wraps the entry in 'I'; Opal's String answers
    # [] to #instance_variables, so that route - and the ivar round trip -
    # is out of reach here)
    %x{ Opal.str(body, "BINARY") }
  end

  def self._load(str)
    str = str.to_s

    if `str.length` == 8
      high = `get_u32le(str, 0)`
      low  = `get_u32le(str, 4)`

      if (high >> 31) & 1 == 1
        utc   = ((high >> 30) & 1) == 1
        year  = 1900 + ((high >> 14) & 0x3FF)
        mon   = ((high >> 10) & 0xF) + 1
        mday  = (high >> 5) & 0x1F
        hour  = high & 0x1F
        min   = (low >> 26) & 0x3F
        sec   = (low >> 20) & 0x3F
        usec  = low & 0xFFFFF

        if utc
          ::Time.utc(year, mon, mday, hour, min, sec, usec)
        else
          ::Time.local(year, mon, mday, hour, min, sec, usec)
        end
      else
        high -= 0x100000000 if high >= 0x80000000
        ::Time.at(high, low & 0xFFFFF).getutc
      end
    else
      # Opal's zone-name part (see #_dump)
      n     = `str.charCodeAt(0)`
      name  = `str.slice(1, 1 + n)`
      epoch = `get_u32le(str, 1 + n)`
      off   = `get_u32le(str, 5 + n)`
      epoch -= 0x100000000 if epoch >= 0x80000000
      off   -= 0x100000000 if off   >= 0x80000000

      t = ::Time.at(epoch, 0).getlocal(off)
      unless name.empty?
        # (a class that implements .find_timezone gets its zone object back;
        # the plain Time keeps the name as a String zone)
        zone = self.respond_to?(:find_timezone) ? self.find_timezone(name) : name
        %x{ t.$$zone = zone }
      end
      t
    end
  end

  class << self
    alias mktime local
    alias utc gm
  end

  alias ctime asctime
  alias dst? isdst
  alias getutc getgm
  alias gmtoff gmt_offset
  alias mday day
  alias month mon
  alias tv_sec to_i
  alias tv_nsec nsec
  alias tv_usec usec
  alias utc gmtime
  alias utc? gmt?
  alias utc_offset gmt_offset
end
