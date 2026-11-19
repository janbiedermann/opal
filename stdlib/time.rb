# backtick_javascript: true

class Time
  def self.parse(str)
    %x{
      var d = Date.parse(str);
      if (d !== d) {
        // parsing failed, d is a NaN
        // probably str is not in ISO 8601 format, which is the only format, required to be supported by Javascript
        // try to make the format more like ISO or more like Chrome and parse again
        str = str.replace(/^(\d+)([\./])(\d+)([\./])?(\d+)?/, function(matched_sub, c1, c2, c3, c4, c5, offset, orig_string) {
          if ((c2 === c4) && c5) {
            // 2007.10.1 or 2007/10/1 are ok, but 2007/10.1 is not, convert to 2007-10-1
            return c1 + '-' + c3 + '-' + c5;
          } else if (c3 && !c4) {
            // 2007.10 or 2007/10
            // Chrome and Ruby can parse "2007/10", assuming its "2007-10-01", do the same
            return c1 + '-' + c3 + '-01';
          };
          return matched_sub;
        });
        d = Date.parse(str);
      }
      return new Date(d);
    }
  end

  ##
  # The ISO-8601 parser CRuby's Time.xmlschema and Time.iso8601 answer: the
  # extended date form, the time with or without its seconds and fraction, and
  # the zone as Z, z or a +HH:MM (or +HHMM) offset. A string with no date and no
  # time is the ArgumentError the callers of these two rescue. A string with no
  # zone is read as local time, as CRuby reads it.

  ISO8601_PATTERN = %r{
    \A
      (?:(\d{4})-(\d{2})-(\d{2}))?
      (?:[Tt ](\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?)?
      (?:\s*(Z|z|[+-]\d{2}:?\d{2}))?
    \z
  }x

  def self.xmlschema(str)
    match = ISO8601_PATTERN.match(str)
    year, month, day, hour, minute, second, fraction, zone = match && match.captures

    if year.nil? && hour.nil?
      raise ArgumentError, "no time information in #{str.inspect}"
    end

    # The fraction belongs to the second. Opal's Time keeps microseconds, so
    # digits past the sixth drop out the way they do when the second is read
    # back with #usec; CRuby keeps them as a Rational. A second of 60 (a leap
    # second) rolls into the next minute, which is what Date.UTC makes of it.
    usec = fraction && !fraction.empty? ? fraction[0, 6].ljust(6, "0").to_i : nil
    args = [year.to_i, (month || 1).to_i, (day || 1).to_i,
      hour.to_i, minute.to_i, second.to_i]

    if zone.nil?
      Time.local(*args, usec)
    else
      instant = Time.utc(*args, usec)
      offset = zone_offset(zone)
      offset.zero? ? instant : instant - offset
    end
  end

  # Named zones CRuby's Time.zone_offset knows: the RFC 822 abbreviations
  # and the single letter military zones, in hours.
  ZONE_OFFSETS = { # :nodoc:
    'UTC' => 0, 'Z' => 0, 'UT' => 0, 'GMT' => 0,
    'EST' => -5, 'EDT' => -4, 'CST' => -6, 'CDT' => -5,
    'MST' => -7, 'MDT' => -6, 'PST' => -8, 'PDT' => -7,
    'A' => 1, 'B' => 2, 'C' => 3, 'D' => 4, 'E' => 5, 'F' => 6,
    'G' => 7, 'H' => 8, 'I' => 9, 'K' => 10, 'L' => 11, 'M' => 12,
    'N' => -1, 'O' => -2, 'P' => -3, 'Q' => -4, 'R' => -5, 'S' => -6,
    'T' => -7, 'U' => -8, 'V' => -9, 'W' => -10, 'X' => -11, 'Y' => -12,
  }.freeze

  # :nodoc:
  NUMERIC_ZONE_PATTERN = /\A([+-])(\d\d)(:?)(\d\d)(?:\3(\d\d))?\z/

  # CRuby's Time.zone_offset: seconds east of UTC for a numeric zone
  # (+HH, +HHMM, +HH:MM, +HH:MM:SS), for a named zone in ZONE_OFFSETS, or
  # for the machine's own zone name in winter or summer; nil when unknown.
  def self.zone_offset(zone, year = now.year)
    zone = zone.to_s.upcase

    if (match = NUMERIC_ZONE_PATTERN.match(zone))
      sign, hour, _sep, min, sec = match.captures
      seconds = hour.to_i * 3600 + min.to_i * 60 + (sec || "0").to_i
      sign == "-" ? -seconds : seconds
    elsif zone.match?(/\A[+-]\d\d\z/)
      zone.to_i * 3600
    elsif ZONE_OFFSETS.include?(zone)
      ZONE_OFFSETS[zone] * 3600
    else
      found = nil
      [Time.local(year, 1, 1), Time.local(year, 7, 1)].each do |time|
        name = time.zone
        if name && name.upcase == zone
          found = time.utc_offset
          break
        end
      end
      found
    end
  end

  class << self
    alias iso8601 xmlschema
  end

  ##
  # Time.rfc2822 and Time.httpdate, the parsers for the e-mail and HTTP date
  # formats CRuby ships in its time library. Opal's Time has no
  # #localtime(utc_offset) to tag the parsed zone, so these answer the same
  # instant as a UTC Time where CRuby answers one in the named zone; == and
  # every arithmetic comparison read the instant, so they agree either way.

  MONTH_ABBREVIATIONS = { # :nodoc:
    'JAN' => 1, 'FEB' => 2, 'MAR' => 3, 'APR' => 4, 'MAY' => 5, 'JUN' => 6,
    'JUL' => 7, 'AUG' => 8, 'SEP' => 9, 'OCT' => 10, 'NOV' => 11, 'DEC' => 12,
  }.freeze

  # RFC 2822 allows (comments) wherever whitespace is, so the pattern stays
  # unanchored at the end: the folded-whitespace grammar also lets the
  # colons of the time be padded, hence the \s*:\s* shapes. A comment glued
  # inside a token ("09(comment):") still fails, as CRuby's rejects it.
  RFC2822_PATTERN = %r{
    \A\s*
      (?:(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)\s*,\s*)?
      (\d{1,2})\s+
      (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+
      (\d{2,})\s+
      (\d{2})\s*:\s*(\d{2})
      (?:\s*:\s*(\d{2}))?
      \s+
      ([+-]\d{4}|
       UT|GMT|EST|EDT|CST|CDT|MST|MDT|PST|PDT|[A-IK-Z])
  }ix

  def self.rfc2822(str)
    match = RFC2822_PATTERN.match(str)
    if match.nil?
      raise ArgumentError, "not RFC 2822 compliant date: #{str.inspect}"
    end

    day, month, year, hour, minute, second, zone = match.captures

    # Two and three digit years are completed as RFC 2822 prescribes.
    year = year.to_i
    year += year < 50 ? 2000 : 1900 if match[3].length <= 3

    # The wall time read from the string is west (or east) of UTC by the
    # zone's offset, so the instant is that wall time shifted back.
    offset = zone_offset(zone) || 0
    Time.utc(year, MONTH_ABBREVIATIONS[month.upcase], day.to_i,
      hour.to_i, minute.to_i, (second || "0").to_i) - offset
  end

  class << self
    alias rfc822 rfc2822
  end

  # The three HTTP-date forms RFC 2616 admits, checked in CRuby's order:
  # RFC 1123, RFC 850 and asctime. \x20 stays a literal space under /x, as
  # the formats demand exactly one (asctime pads its day with a space).
  HTTP_RFC1123_PATTERN = %r{
    \A\s*(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),\x20
      (\d{2})\x20(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\x20
      (\d{4})\x20(\d{2}):(\d{2}):(\d{2})\x20GMT\s*\z
  }ix

  # :nodoc:
  HTTP_RFC850_PATTERN = %r{
    \A\s*(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday),\x20
      (\d\d)-(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)-(\d\d)\x20
      (\d\d):(\d\d):(\d\d)\x20GMT\s*\z
  }ix

  # :nodoc:
  HTTP_ASCTIME_PATTERN = %r{
    \A\s*(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)\x20
      (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\x20(\d\d|\x20\d)\x20
      (\d\d):(\d\d):(\d\d)\x20(\d{4})\s*\z
  }ix

  def self.httpdate(str)
    if HTTP_RFC1123_PATTERN.match?(str)
      rfc2822(str).utc
    elsif (match = HTTP_RFC850_PATTERN.match(str))
      day, month, year, hour, minute, second = match.captures
      year = year.to_i
      year += year < 50 ? 2000 : 1900
      Time.utc(year, MONTH_ABBREVIATIONS[month.upcase], day.to_i,
        hour.to_i, minute.to_i, second.to_i)
    elsif (match = HTTP_ASCTIME_PATTERN.match(str))
      month, day, hour, minute, second, year = match.captures
      Time.utc(year.to_i, MONTH_ABBREVIATIONS[month.upcase], day.to_i,
        hour.to_i, minute.to_i, second.to_i)
    else
      raise ArgumentError, "not RFC 2616 compliant date: #{str.inspect}"
    end
  end

  def self.def_formatter(name, format, on_utc: false, utc_tz: nil, tz_format: nil, fractions: false, on: self)
    on.define_method name do |fdigits = 0|
      case self
      when defined?(::DateTime) && ::DateTime
        date = on_utc ? new_offset(0) : self
      when defined?(::Date) && ::Date
        date = ::Time.utc(year, month, day)
      when ::Time
        date = on_utc ? getutc : self
      end
      str = date.strftime(format)
      str += date.strftime(".%#{fdigits}N") if fractions && fdigits > 0
      if utc_tz
        str += utc ? utc_tz : date.strftime(tz_format)
      elsif tz_format
        str += date.strftime(tz_format)
      end
      str
    end
  end

  def_formatter :rfc2822, '%a, %d %b %Y %T ', utc_tz: '-00:00', tz_format: '%z'
  alias rfc822 rfc2822
  def_formatter :httpdate, '%a, %d %b %Y %T GMT', on_utc: true
  # Time#iso8601/#xmlschema need CRuby's >=4-digit year and the offset split,
  # and corelib/time.rb now implements both; re-defining them here through
  # def_formatter used to clobber the corelib version (its %FT%T spells a
  # 12-year AD year "12" and always ended UTC times in Z).

  def to_date
    Date.wrap(self)
  end

  def to_datetime
    DateTime.wrap(self)
  end

  def to_time
    self
  end
end

require 'date'
