# backtick_javascript: true

class DateTime < Date
  # @private
  # An offset as Time takes it: a DateTime's offset is a fraction of a day
  # (Rational(11, 48) is +05:30) - CRuby's offset_to_sec: an Integer only
  # counts for -1/0/1, anything beyond +/-1 day is invalid, and val2off
  # ignores an invalid offset as 0 (it only warns).
  def self._offset_seconds(offset)
    return offset if offset.is_a?(::String) # read through the zone grammar (Time.new seam)
    if offset.is_a?(::Integer)
      return offset >= -1 && offset <= 1 ? offset * 86_400 : 0
    end
    v = offset * 86_400
    return 0 if v < -86_400 || v > 86_400
    v.round
  rescue ::NoMethodError
    raise ::ArgumentError, "#{offset.inspect} is not numeric"
  end

  # @private
  # The offset (in seconds) a time string ends with, if any: numeric,
  # Z/UTC/GMT/UT, or the US zones of RFC 2822 (which Date.parse knows).
  ZONE_OFFSETS = { 'Z' => 0, 'UTC' => 0, 'GMT' => 0, 'UT' => 0, 'EST' => -5, 'EDT' => -4, 'CST' => -6, 'CDT' => -5,
                   'MST' => -7, 'MDT' => -6, 'PST' => -8, 'PDT' => -7 }.freeze

  # @private the slot index of the offset and the reform start per shape
  DT_OFF_SLOT = { 'civil' => 6, 'jd' => 4, 'ordinal' => 5, 'commercial' => 6 }
  DT_START_SLOT = { 'civil' => 7, 'jd' => 5, 'ordinal' => 6, 'commercial' => 7 }

  # @private the slot order of each shape (the rb_scan_args fall-through
  # case order, highest first) with its num2int_with_frac guard: the
  # argc beyond which a fractional argument there is an 'invalid
  # fraction' Date::Error, and the day-scale factor of the fraction
  DT_SLOT_ORDER = {
    'civil' => [[5, 99, 1.0 / 86_400], [4, 5, 1.0 / 1440], [3, 4, 1.0 / 24], [2, 3, 1], [1, nil, 0], [0, nil, 0]],
    'jd' => [[3, 99, 1.0 / 86_400], [2, 3, 1.0 / 1440], [1, 2, 1.0 / 24], [0, 1, 1]],
    'ordinal' => [[4, 99, 1.0 / 86_400], [3, 4, 1.0 / 1440], [2, 3, 1.0 / 24], [1, 2, 1], [0, nil, 0]],
    'commercial' => [[5, 99, 1.0 / 86_400], [4, 5, 1.0 / 1440], [3, 4, 1.0 / 24], [2, 3, 1], [1, nil, 0], [0, nil, 0]],
  }

  # @private each slot's day scale times 86400: the SECOND scale a
  # Rational slot argument's fraction is carried at (exact Rationals
  # never pass through a Double in _dt_new)
  DT_SEC_SCALE = {
    'civil' => { 5 => 1, 4 => 60, 3 => 3600 },
    'jd' => { 3 => 1, 2 => 60, 1 => 3600, 0 => 86_400 },
    'ordinal' => { 4 => 1, 3 => 60, 2 => 3600 },
    'commercial' => { 5 => 1, 4 => 60, 3 => 3600 },
  }

  class << self
    def now
      wrap Time.now
    end

    def _zone_offset(str)
      if (m = str.match(/(?:\d|\s)(?:UTC|GMT)?([+-])(\d\d):?(\d\d)\s*\z/))
        (m[1] == '-' ? -1 : 1) * (m[2].to_i * 3600 + m[3].to_i * 60)
      elsif (m = str.match(/(?:\d|\s)([A-Z]{1,3})\s*\z/)) && DateTime::ZONE_OFFSETS.key?(m[1])
        DateTime::ZONE_OFFSETS[m[1]] * 3600
      end
    end

    # A zone-less time is at offset 0 (UTC), as in CRuby (Time.parse takes
    # it as local time). CRuby runs Date's parse engine here and feeds the
    # same string's clock and zone into the DateTime - the shared fragment
    # pipeline plus the ISO datetime shape do that here (no Time.parse
    # fallback: it recursed back into this method on an invalid value, and
    # JS Date.parse rolls 2012-13-08 over instead of raising).
    def parse(string, comp = true, start = ::Date::ITALY)
      string = Opal.coerce_to(string, ::String, :to_str)
      sg = ::Date._checked_start(start)
      clock = string.match(/(\d{1,2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?/)
      frags = _parse(string, comp)
      if frags.empty? && clock && (iso = string.match(/\A\s*(-?\d{3,4})-(\d{1,2})-(\d{1,2})[Tt ]/))
        frags = { 'year' => iso[1].to_i, 'mon' => iso[2].to_i, 'mday' => iso[3].to_i }
      end
      begin
        frags = _parse_rules(string, comp) if frags.empty?
        jd = frags.nil? || frags.empty? ? nil : _frag_to_jd(frags, sg)
      rescue ::Date::Error
        nil
      end
      if jd.nil? && clock
        # (the rule table anchors its forms at the end of the string, but
        # CRuby's grammar feeds a DateTime a date part plus a separate
        # clock: retry on the text before the first hh:mm)
        head = string[0...clock.begin(0)].strip
        unless head.empty?
          begin
            frags = _parse_rules(head, comp)
            jd = frags.nil? ? nil : _frag_to_jd(frags, sg)
          rescue ::Date::Error
            nil
          end
        end
      end
      if jd.nil?
        # (the rfc2822 spelling - the leading week day name plus the mail's
        # zone words - is part of CRuby's parse grammar too; the shared
        # _rfc2822 seam reads it, offsets included, and answers its own
        # invalid date for anything it cannot parse)
        return rfc2822(string)
      end
      h = mi = s = 0
      subsec = nil
      if clock
        h = clock[1].to_i
        mi = clock[2].to_i
        s = clock[3].nil? ? 0 : clock[3].to_i
        subsec = Rational(clock[4].to_i, 10 ** clock[4].length) unless clock[4].nil?
      end
      off = _zone_offset(string) || 0
      _dt_new('jd', [jd, h, mi, subsec.nil? ? s : s + subsec, Rational(off, 86_400), sg],
        [0, 0, 0, 0, 0, ::Date::ITALY])
    end

    # (the argc-aware fall-through switches of date_core.c need the true
    # argc for the num2int_with_frac guards, so the factories splat and
    # _dt_new fills CRuby's defaults)
    def new(*args)
      _dt_arity('new', 8, args) { _dt_new('civil', args, [-4712, 1, 1, 0, 0, 0, 0, Date::ITALY]) }
    end

    alias civil new

    def jd(*args)
      _dt_arity('jd', 6, args) { _dt_new('jd', args, [0, 0, 0, 0, 0, Date::ITALY]) }
    end

    def ordinal(*args)
      _dt_arity('ordinal', 7, args) { _dt_new('ordinal', args, [-4712, 1, 0, 0, 0, 0, Date::ITALY]) }
    end

    def commercial(*args)
      _dt_arity('commercial', 8, args) { _dt_new('commercial', args, [-4712, 1, 1, 0, 0, 0, 0, Date::ITALY]) }
    end

    # @private rb_scan_args' arity answer for the shapes (all optional)
    def _dt_arity(name, max, args) # @private
      if args.length > max
        raise ::ArgumentError, "wrong number of arguments (given #{args.length}, expected 0..#{max})"
      end
      yield
    end

    def rfc2822(str)
      _from_rfc(_rfc2822(str))
    end

    alias rfc822 rfc2822

    # @private build a DateTime from the rfc2822 fragments, in the mail's zone
    def _from_rfc(hash) # @private
      raise ::Date::Error, 'invalid date' if hash.nil? || hash.empty?
      offset = hash[:offset]
      offset = 0 if offset.nil?
      new(hash[:year], hash[:mon], hash[:mday], hash[:hour] || 0, hash[:min] || 0, hash[:sec] || 0, Rational(offset, 86_400))
    end

    # @private the shared body of the four constructors, a port of the
    # rb_scan_args fall-through switches of date_core.c (datetime_initialize,
    # datetime_s_jd, datetime_s_ordinal, datetime_s_commercial). A
    # fraction in an argument is stored at DAY scale in fr2 and OVERWRITTEN
    # by each later case (not carried into the next unit's integer -
    # DateTime.new(2001,2,3,0,5.5) is 00:05:30, hour 24 adds one day at the
    # JD level); only an argc-aware body tells the 'invalid fraction'
    # guards, so the slots run in the C case order below.
    def _dt_new(kind, given, defaults) # @private
      n = given.length
      full = defaults.each_with_index.map { |dft, i| i < n ? given[i] : dft }
      off_v = full[DateTime::DT_OFF_SLOT.fetch(kind)]
      off_v = 0 if off_v.nil?
      off_secs = _offset_seconds(off_v)
      start_v = full[DateTime::DT_START_SLOT.fetch(kind)]
      start_v = Date::ITALY if start_v.nil?
      start_v = start_v.to_f if start_v.is_a?(::Rational)
      # (the JS core stays Double-based for Float arguments - the
      # microsecond rounding below restores the intended µs there. A
      # RATIONAL argument is split on the Ruby side instead: integer part
      # for the JS scan, the fraction as an exact [num, den] in that
      # slot's SECOND scale, so nanosecond-level fractions (sec_fraction,
      # %N/%9N/%12N) survive the Time handoff exactly)
      ef_r = `({})`
      full = full.each_with_index.map do |v, i|
        unless v.is_a?(::Rational)
          v
        else
          fl = v.floor
          fr = v - fl
          sc = DateTime::DT_SEC_SCALE.fetch(kind)[i]
          if fr.zero?
            fl
          elsif sc.nil?
            # (a day-scale slot: the JS Double scan keeps the fraction for
            # the num2int_with_frac guard and the fr2 day shift)
            v.to_f
          else
            sfr = fr * sc
            # (a JS object, not a Ruby Array: unfilled slots must read as
            # undefined in the scan below - Opal nil is JS-truthy)
            `#{ef_r}[#{i}] = [#{sfr.numerator}, #{sfr.denominator}]`
            fl
          end
        end
      end
      %x{
        var J = Opal.dateJd, argc = #{n}, f = #{full}, exf = #{ef_r};
        var slots = #{DateTime::DT_SLOT_ORDER.fetch(kind)}, gi, sg = J.toSg(#{start_v});
        if (isNaN(sg) || (isFinite(sg) && !J.validStart(sg))) sg = 2299161;

        var fr2 = 0, ef = null;
        // (the C *_trunc helpers are floor-based: f_idiv/f_mod, so a
        // negative argument's fraction is non-negative - -60.5 seconds
        // splits as -61 + 0.5, and -61 fails c_valid_time's fold)
        function trunc(v) {
          if (typeof v === "number") { if (!isFinite(v)) { #{::Kernel.raise ::Date::Error, 'invalid date'}; } return Math.floor(v); }
          #{::Kernel.raise ::Date::Error, 'invalid date'};
          return null;
        }
        function fracOf(v) { return typeof v === "number" ? v - Math.floor(v) : 0; }
        // num2int_with_frac at one switch case: the guard ran iff the case
        // executed (an argument exists at its slot), and its fraction
        // REPLACES fr2 at the day scale
        function numInt(i, guard, scale) {
          var e = exf[i];
          var fr = e ? e[0] / e[1] : fracOf(f[i]);
          f[i] = trunc(f[i]);
          if (guard !== null && guard !== nil && i < argc && fr !== 0) {
            if (argc > guard) { #{::Kernel.raise ::Date::Error, 'invalid fraction'}; return; }
            fr2 = e ? fr / 86400 : fr * scale;
            ef = e || null;
          }
        }
        // c_valid_time_p: the single fold of negatives, the range checks,
        // and canon24oc (hour 24 becomes one day at the JD level)
        function validTime(h, mi, se) {
          if (h < 0) h += 24;
          if (mi < 0) mi += 60;
          if (se < 0) se += 60;
          if (h < 0 || h > 24 || mi < 0 || mi > 59 || se < 0 || se > 59 || (h === 24 && (mi > 0 || se > 0)))
            { #{::Kernel.raise ::Date::Error, 'invalid date'}; return; }
          if (h === 24) { h = 0; fr2 += 1; }
          clock = [h, mi, se];
        }

        var clock, day_jd;
        for (gi = 0; gi < slots.length; gi++) numInt(slots[gi][0], slots[gi][1], slots[gi][2]);

        if (#{kind} === "civil") {
          var civil = J.validCivil(f[0], f[1], f[2], sg);
          if (civil === null) { #{::Kernel.raise ::Date::Error, 'invalid date'}; }
          day_jd = J.civilToJd(civil[0], civil[1], civil[2], sg);
          validTime(f[3], f[4], f[5]);
        }
        else if (#{kind} === "jd") {
          day_jd = f[0];
          validTime(f[1], f[2], f[3]);
        }
        else if (#{kind} === "ordinal") {
          var ord = J.validOrdinal(f[0], f[1], sg);
          if (ord === null) { #{::Kernel.raise ::Date::Error, 'invalid date'}; }
          day_jd = ord[2];
          validTime(f[2], f[3], f[4]);
        }
        else {
          var comm = J.validCommercial(f[0], f[1], f[2], sg);
          if (comm === null) { #{::Kernel.raise ::Date::Error, 'invalid date'}; }
          day_jd = comm[3];
          validTime(f[3], f[4], f[5]);
        }

        // fr2 (the day-scale fraction, maybe hour 24's whole day) shifts the
        // day number; the rest rides above the clock's own seconds, and a
        // full day rides into the JD as well (Time rejects a 43200th second)
        var jd_final = day_jd + Math.floor(fr2);
        var rest = fr2 - Math.floor(fr2);
        var tot, hh, mm, sec_arg, carry;
        if (ef !== null) {
          // (the exact Rational fraction: whole seconds join the clock and
          // the rest reaches Time as an exact Rational second, so a
          // nanosecond-level fraction stays one - sec_fraction and %N read
          // the subsec back untouched)
          var wsec = Math.floor(ef[0] / ef[1]), fsec = ef[0] - wsec * ef[1];
          var secs = clock[0] * 3600 + clock[1] * 60 + clock[2] + wsec;
          carry = Math.floor(secs / 86400);
          jd_final += carry; secs -= carry * 86400;
          hh = Math.floor(secs / 3600); mm = Math.floor(secs / 60) % 60;
          tot = secs % 60;
          sec_arg = fsec === 0 ? tot : #{::Rational}.$reduce(tot * ef[1] + fsec, ef[1]);
        }
        else {
          // (a Double fraction sums at WHOLE-MICROSECOND resolution: adding
          // the day fraction as a plain Double lands at 29.000000999999997
          // for a 29.000001 argument and Time's usec seam truncates that to
          // 0 - rounding to the microsecond restores the intended instant,
          // and Time gets it as an exact Rational second)
          var us = Math.round((clock[0] * 3600 + clock[1] * 60 + clock[2]) * 1e6 + rest * 86400e6);
          carry = Math.floor(us / 86400e6);
          jd_final += carry; us -= carry * 86400e6;
          tot = Math.floor(us / 1e6);
          var uf = us - tot * 1e6;
          hh = Math.floor(tot / 3600); mm = Math.floor(tot / 60) % 60;
          sec_arg = uf === 0 ? tot % 60 : #{::Rational}.$reduce((tot % 60) * 1e6 + uf, 1e6);
        }
        var c = J.jdToCivil(jd_final, sg);

        var result = #{allocate};
        result.date = #{::Time}.$new(c[0], c[1], c[2], hh, mm, sec_arg, #{off_secs});
        result.start = #{start_v};
        self._dt_out = result;
      }
      `self._dt_out`
    end
  end

  def_delegators :@date, :min, :hour, :sec
  alias minute min
  alias second sec

  def sec_fraction
    # (the Time's exact subsec Rational, nanoseconds kept - CRuby's
    # DateTime answers the fraction as it was given)
    @date.subsec
  end

  alias second_fraction sec_fraction

  def offset
    @date.gmt_offset / (24 * 3600r)
  end

  # CRuby's DateTime answers the ajd with the clock folded in (a noon
  # DateTime answers a whole number) and the day fraction the local
  # time-of-day as a Rational of the day
  def ajd
    num = _ajd_day * 86_400 + _ajd_secs_of_day
    r = @date.usec.zero? ? Rational(num, 86_400) : Rational(num * 1e6 + @date.usec, 86_400_000_000)
    r.denominator == 1 ? r.to_i : r
  end

  # @private the ajd split for the _ajd_diff seam: a whole (integer) day
  # plus the seconds inside that day and its microseconds. The whole ajd
  # in seconds is a sum past 2**53, where corelib's Integer+Rational
  # arithmetic answers a double-rationalized mess; the difference of two
  # split DateTimes keeps every number small and exact
  def _ajd_day # @private
    jd
  end

  def _ajd_secs_of_day # @private
    hour * 3600 + min * 60 + sec - @date.gmt_offset - 43_200
  end

  def _ajd_usecs # @private
    @date.usec
  end

  def day_fraction
    (hour * 3600 + min * 60 + sec + sec_fraction - offset * 86_400) / 86_400r
  end

  # (CRuby's DateTime#zone is the offset spelled +HH:MM, never a name)
  def zone
    off  = offset.to_r
    sign = off.negative? ? '-' : '+'
    secs = off.abs.to_i
    format('%s%02d:%02d', sign, secs / 3600, (secs / 60) % 60)
  end

  # (CRuby's DateTime#to_s is the ISO8601 form, not Date's plain day)
  def to_s
    strftime('%FT%T%:z')
  end

  # (CRuby's key set: the Date keys plus the clock ones and zone;
  # sec_fraction answers a Rational; unknown names are ignored)
  def deconstruct_keys(keys)
    unless keys.nil? || keys.is_a?(::Array)
      # (the numeric class names match CRuby's; Opal's Number/Float naming
      # would answer "Number" for an Integer - same seam as Time)
      name = if keys.is_a?(::Integer) then 'Integer'
             elsif keys.is_a?(::Float) then 'Float'
             else keys.class
             end
      ::Kernel.raise ::TypeError, "wrong argument type #{name} (expected Array or nil)"
    end

    all = {
      year: year, month: month, day: day, yday: yday, wday: wday,
      hour: hour, min: min, sec: sec, sec_fraction: sec_fraction, zone: zone,
    }
    return all if keys.nil?

    all.select { |k, _v| keys.include?(k) }
  end

  # (DateTime's + and - are day-based; a non-Numeric other than a Date is
  # CRuby's "expected numeric" TypeError, and a Date on the left of -
  # answers the Rational day difference)
  def +(other)
    unless other.is_a?(::Numeric)
      ::Kernel.raise ::TypeError, 'expected numeric'
    end
    ::DateTime.wrap @date + (other * 86_400)
  end

  def -(other)
    return _ajd_diff(other) if other.is_a?(::Date)
    unless other.is_a?(::Numeric)
      ::Kernel.raise ::TypeError, 'expected numeric'
    end
    ::DateTime.wrap @date - (other * 86_400)
  end

  # (keeps the instant and re-reads the civil clock in the new offset:
  # corelib Time carries the UTC instant plus a zone tag, so retagging it
  # is the whole shift - a String spelling is read through the same
  # grammar Time.new/getlocal take)
  def new_offset(offset = 0)
    new_date = clone
    # (corelib Time keeps the tag as seconds in its $$timezone property)
    off = ::DateTime._offset_seconds(offset)
    secs = off.is_a?(::String) ? ::Time.at(0).utc.getlocal(off).utc_offset : off
    `new_date.date.$$timezone = #{secs.nil? ? 0 : secs.to_i}; new_date.date.$$utc_flag = false`
    new_date
  end

  def to_datetime
    self
  end

  # the instant's civil date read through the proleptic Gregorian (what a
  # Time shows): a Julian-side DateTime keeps its offset but answers the
  # reformed civil day, as CRuby's to_time does
  def to_time
    tod = hour * 3600 + min * 60 + sec + sec_fraction * 1
    jd_day = `Opal.dateJd.civilToJd(#{year}, #{month}, #{day}, Opal.dateJd.toSg(#{start}))`
    c = `Opal.dateJd.jdToCivil(#{jd_day} + (#{tod} < 0 ? 1 : 0), -Infinity)`
    tod += 86_400 if tod.negative?
    Time.new(c[0], c[1], c[2], (tod / 3600).to_i, ((tod % 3600) / 60).to_i, tod % 60, @date.gmt_offset)
  end

  def to_date
    Date.new(year, month, day)
  end
end
