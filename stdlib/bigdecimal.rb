# backtick_javascript: true

class BigDecimal < Numeric; end

require 'bigdecimal/bignumber'

module Kernel
  # CRuby's Kernel#BigDecimal(value, digits = 0, exception: true).
  # With exception: false an unparseable value answers nil instead of
  # raising; digits rounds a Float initial (a String's precision is
  # left alone, an Integer's too).
  def BigDecimal(initial, digits = 0, exception: true)
    unless exception == true || exception == false
      raise ArgumentError, "expected true or false as exception: #{exception.inspect}"
    end
    return initial if BigDecimal === initial

    digits = `Opal.coerce_to(digits, Opal.Integer, 'to_int')`
    raise ArgumentError, 'negative precision' if digits < 0

    bigdecimal = BigDecimal.allocate
    if bigdecimal.bd_parse(initial, digits).nil?
      return nil if exception == false
      raise TypeError, "can't convert nil into BigDecimal" if initial.nil?
      raise ArgumentError, "invalid value for BigDecimal(): #{initial.inspect}"
    end
    bigdecimal
  end
end

class BigDecimal < Numeric
  # The version drives the ruby/spec version_is guards; the semantics
  # ported here follow bigdecimal 3.3/4.0: Infinity results where MRI
  # overflows, the modulo-with-Infinity-divisor sign rules, the
  # ZeroDivisionError from %/remainder/divmod/div, the 4.0 divmod and
  # div FloatDomainError raises and the shortest-decimal Float
  # conversion.
  VERSION = '4.0.1'

  ROUND_MODE = 256

  # The ROUND_* values follow MRI; the bignumber.js numbers are
  # translated by the $BDH.rm helper.
  ROUND_UP = 1
  ROUND_DOWN = 2
  ROUND_HALF_UP = 3
  ROUND_HALF_DOWN = 4
  ROUND_CEILING = 5
  ROUND_FLOOR = 6
  ROUND_HALF_EVEN = 7

  # EXCEPTION_INFINITY and EXCEPTION_OVERFLOW share the bit 1, as in
  # MRI.
  EXCEPTION_ALL = 0xff
  EXCEPTION_INFINITY = 0x01
  EXCEPTION_NaN = 0x02
  EXCEPTION_OVERFLOW = 0x01
  EXCEPTION_UNDERFLOW = 0x04
  EXCEPTION_ZERODIVIDE = 0x10

  SIGN_NaN = 0
  SIGN_POSITIVE_ZERO = 1
  SIGN_NEGATIVE_ZERO = -1
  SIGN_POSITIVE_FINITE = 2
  SIGN_NEGATIVE_FINITE = -2
  SIGN_POSITIVE_INFINITE = 3
  SIGN_NEGATIVE_INFINITE = -3

  # MRI carries the coefficient in base-10**9 words; the specs pin the
  # constant itself.
  BASE = 1000000000

  # MRI's BigDecimal.double_fig: the significant digits of a Float.
  def self.double_fig
    16
  end

  %x{
    // File-shared decimal helpers over the vendored bignumber.js core.
    // The core's default RANGE clamps exponents at +/-1e7, below what
    // the specs carry (1E200000000 stays finite while 1e20000000000
    // becomes Infinity); POW_PRECISION 0 keeps powers exact.
    var $BN = #{BigNumber};
    $BN.config({ RANGE: 1000000000, MODULO_MODE: 1, POW_PRECISION: 0 });

    var $BDH = {
      // MRI rounding-mode numbers map onto bignumber.js's.
      rm: function (mode) {
        var map = [0, 0, 1, 4, 5, 2, 3, 6];
        return map[mode] === undefined ? 4 : map[mode];
      },
      flags: 0,     // the EXCEPTION_* bits, mirrored from the class
      rmbn: 4,      // the global ROUND_MODE, as a bignumber.js number
      limit: 0,     // the global limit, mirrored from BigDecimal.limit

      wrap: function (bn) { return #{BigDecimal}.$wrap_bd(bn); },

      bn: function (v) { return new $BN(v); },

      num: function (v) { return new $BN(Object.is(v, -0) ? '-0' : String(v)); },

      // MRI reads a Double operand through at most 16 significant
      // decimal digits: the shortest round-trip digits, truncated
      // (comparison_spec's "16 significant decimal digits" pins).
      // A whole-valued Double is an Integer in Opal's number model,
      // and MRI's Integer conversion is exact, so those keep their
      // full shortest form
      floatBn: function (v) {
        if (!isFinite(v)) return new $BN(Object.is(v, -0) ? '-0' : String(v));
        var bn = new $BN(String(v));
        if (!Number.isInteger(v) && bn.sd() > 16) bn = bn.toDigits(16, 1);
        return bn;
      },

      // the coefficient as a digit string (bignumber.js stores base-1e14
      // chunks; the padding mirrors the library's own renderer)
      digits: function (bn) {
        var c = bn.c, out = String(c[0]), i;
        for (i = 1; i < c.length; i++)
          out += '00000000000000'.slice(0, 14 - String(c[i]).length) + c[i];
        for (i = out.length - 1; out.charCodeAt(i) === 48 && i > 0; i--);
        return out.slice(0, i + 1);
      },

      // MRI's BigDecimal#precision: the significant digits, but a value
      // reaching left of the decimal point counts the zeros too
      // (BigDecimal("2E55") has precision 56).
      miprec: function (bn) {
        if (!bn.c || !bn.c[0]) return 1;
        return Math.max(bn.sd(), bn.e + 1);
      },

      // MRI's division precision: an explicit precision wins, then the
      // global limit, then max(precx, precy, double_fig) + double_fig.
      prec: function (x, y, p) {
        if (p != null && p > 0) return p;
        if ($BDH.limit > 0) return $BDH.limit;
        return Math.max($BDH.miprec(x), $BDH.miprec(y), 16) + 16;
      },

      // MRI's division: exact when the exact quotient fits the
      // precision, otherwise the quotient rounded to p significant
      // digits. The core's div counts decimal places, so normalize the
      // operands first.
      divSig: function (x, y, p, rm) {
        if (p == null || p <= 0) p = $BDH.prec(x, y, null);
        if (!x.s || !y.s) return new $BN(NaN);
        var xi = !x.c, yi = !y.c;
        if (xi || yi) {
          if (xi && yi) return new $BN(NaN);
          if (yi) return new $BN(x.s * y.s * 0);
          return new $BN(x.s === y.s ? Infinity : -Infinity);
        }
        if (!y.c[0])
          return x.c[0] ? new $BN(x.s === y.s ? Infinity : -Infinity) : new $BN(NaN);
        if (!x.c[0]) return new $BN(x.s * y.s * 0);
        // one BigInt divmod of the mantissa digits at three guard
        // digits decides the quotient, its exactness (a zero
        // remainder) and the sticky tail; bignumber's decimal long
        // division costs ~4x this at MRI's 30+-digit precisions
        var sx = $BDH.digits(x), sy = $BDH.digits(y);
        var n = p + 3 + Math.max(0, sy.length - sx.length + 1);
        var num = BigInt(sx) * BigInt(10) ** BigInt(n);
        var qq = num / BigInt(sy);
        var rr = num % BigInt(sy);
        var shift = x.e - sx.length - y.e + sy.length - n;
        var q = new $BN((x.s === y.s ? '' : '-') + qq.toString() + 'e' + shift);
        if (rr === BigInt(0) && q.sd() <= p) return q;
        return q.toDigits(p, rm);
      },

      // arith kind: 0 +, 1 -, 2 *, 3 /; the limit rounds a +- * result
      // to p significant digits, division folds it into the precision.
      arith: function (x, y, kind, p) {
        if (kind === 3) return $BDH.divSig(x, y, $BDH.prec(x, y, p), $BDH.rmbn);
        var r = kind === 0 ? x.plus(y) : kind === 1 ? x.minus(y) : x.times(y);
        r = $BDH.check(r);
        var d = (p != null && p > 0) ? p : $BDH.limit;
        if (d > 0 && r.isFinite()) r = r.toDigits(d, $BDH.rmbn);
        return r;
      },

      // round to n decimal places; n may be negative (round to 10**-n;
      // the core's round rejects negative dp)
      roundDP: function (x, n, rm) {
        if (x.isNaN() || !x.isFinite()) return x;
        if (n >= 0) return x.round(n, rm);
        return x.shift(n).round(0, rm).shift(-n);
      },

      // the Integer answer for small values, a BigDecimal copy for big
      // ones (Opal's Integer is a JS Number; no bignum exists)
      intValue: function (bn) {
        if (bn.isFinite() && bn.abs().cmp('9007199254740991') <= 0) {
          var n = Number(bn.toFixed());
          return n === 0 ? 0 : n;
        }
        return $BDH.wrap(bn);
      },

      // to_i answers Opal's Integer model directly: a JS Number, the
      // same double Opal's own `2 * 10 ** 4000` answers (to_i_spec's
      // bignum expectation is that double); MRI's to_i has no -0
      intNum: function (bn) { var n = bn.toNumber(); return n === 0 ? 0 : n; },

      // the EXCEPTION_* report of a computed result (FloatDomainError
      // when the matching flag is set; mode_spec pins it)
      check: function (r) {
        if (r.isNaN()) {
          if ($BDH.flags & 2)
            Opal.$raise(Opal.FloatDomainError, "Computation results in 'NaN' (Not a Number)");
        } else if (!r.isFinite()) {
          if ($BDH.flags & 1)
            Opal.$raise(Opal.FloatDomainError,
              "Computation results in '" + (r.s < 0 ? '-' : '') + "Infinity'");
        }
        return r;
      },

      // the floored (divisor-sign) division: [quotient, modulus]. The
      // zero modulus keeps the sign MRI shows: the dividend's when the
      // dividend is zero, positive otherwise.
      floorMod: function (x, y) {
        var q = x.divToInt(y), p = q.times(y);
        if (p.cmp(x) !== 0 && x.s !== y.s) q = q.minus(1);
        var r = x.minus(q.times(y));
        if (r.c[0] === 0) r.s = x.c[0] ? 1 : x.s;
        return [q, r];
      },

      // the truncated (dividend-sign) division: [quotient, remainder]
      truncMod: function (x, y) {
        var q = x.divToInt(y);
        var r = x.minus(q.times(y));
        if (r.c[0] === 0) r.s = x.s;
        return [q, r];
      },

      minusTrunc: function (x) {
        var r = x.minus(x.trunc());
        if (!r.c[0]) r.s = x.s;
        return r;
      },

      lt0: function (bn) { return bn.cmp(new $BN(0)) < 0; },

      // MRI's String scanner: surrounding whitespace, optional sign,
      // digits with single underscores between digits, an optional
      // fraction (a trailing '.' is allowed at >= 3.1.9), an optional
      // [eEdD] exponent; or NaN/Infinity. Answers null for garbage.
      scan: function (value) {
        var s = typeof value === 'string' ? value.trim() : String(value).trim();
        $BDH.scan_named = false;
        // fast path: the plain decimal form nearly every literal uses,
        // one regex straight into the core (no underscore/D cleanup)
        if (/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(s)) {
          var fast = new $BN(s);
          if (fast.isFinite() &&
              (fast.e > 1000000000 || fast.e < -1000000000))
            fast = new $BN(fast.s * (fast.e > 0 ? Infinity : 0));
          return fast;
        }
        if (/^[+-]?(NaN|Infinity)$/.test(s)) {
          $BDH.scan_named = true;
          return new $BN(s);
        }
        var m = /^([+-]?)(\d[\d_]*(?:\.[\d_]*)?|\.\d[\d_]*)(?:[eEdD]([+-]?\d[\d_]*))?$/.exec(s);
        if (!m) return null;
        var clean = function (part) {
          var out = part.replace(/(\d)_(?=\d)/g, '$1');
          return /_/.test(out) ? null : out;
        };
        // MRI reads one trailing underscore on a plain integer mantissa
        // ("12_" is 12; "1.2_" and "1e2_" stay invalid)
        var cleanM = function (part) {
          if (part.charAt(part.length - 1) === '_' &&
              /^\d+$/.test(part.slice(0, part.length - 1)))
            return part.slice(0, part.length - 1);
          return clean(part);
        };
        var mant = cleanM(m[2]), exp = m[3] === undefined ? '' : clean(m[3]);
        if (mant === null || exp === null) return null;
        mant = mant.replace(/\.$/, '');
        if (mant === '') return null;
        var bn = new $BN(m[1] + mant + (exp ? 'e' + exp : ''));
        // a literal past the exponent horizon answers Infinity/0, as
        // MRI's base-10**9 storage does
        if (bn.isFinite() && (bn.e > 1000000000 || bn.e < -1000000000))
          bn = new $BN(bn.s * (bn.e > 0 ? Infinity : 0));
        return bn;
      },

      // String#to_d's prefix scan: the longest leading number (single
      // underscores between digits allowed); answers the cleaned
      // string or null. Underscore runs stop the scan, as MRI's does.
      scanPrefix: function (value) {
        var DIGITS = '\\d(?:\\d|_\\d)*';
        var re = new RegExp('^\\s*[+-]?(?:' + DIGITS + '(?:\\.(?:' + DIGITS +
          ')?)?|\\.' + DIGITS + ')(?:[eEdD][+-]?' + DIGITS + ')?');
        var m = re.exec(String(value));
        if (!m) return null;
        return m[0].replace(/_/g, '');
      },

      // Kernel#BigDecimal's Rational conversion at p digits.
      ratbn: function (r, p) {
        var num = new $BN(String(r['$numerator']()));
        var den = new $BN(String(r['$denominator']()));
        return $BDH.divSig(num, den, p, 4);
      },

      // the exact [numerator, denominator, sign] of a terminating
      // decimal small enough for JS numbers, else null
      fraction: function (bn) {
        var s = $BDH.digits(bn), e = bn.e;
        var k = s.length - 1 - e, p, q;
        if (k <= 0) { p = Number(s) * Math.pow(10, -k); q = 1; }
        else { p = Number(s); q = Math.pow(10, k); }
        if (!isFinite(p) || !isFinite(q)) return null;
        return [p, q, bn.s];
      },

      gcd: function (a, b) {
        a = Math.abs(a); b = Math.abs(b);
        while (b) { var t = a % b; a = b; b = t; }
        return a;
      },

      // integer power by squaring (the core's pow would loop for a
      // huge exponent); the RANGE check answers Infinity on overflow
      powInt: function (x, n) {
        if (n === 0) return new $BN(1);
        var neg = n < 0;
        n = Math.abs(n);
        var r = new $BN(1), b = x;
        while (n > 0) {
          if (n % 2 === 1) r = r.times(b);
          n = Math.floor(n / 2);
          if (n > 0) {
            b = b.times(b);
            if (b.c && b.c.length > 10000) return $BDH.check(new $BN(x.s < 0 && n % 2 ? -Infinity : Infinity));
          }
        }
        if (neg) r = $BDH.divSig(new $BN(1), r, null, $BDH.rmbn);
        return r;
      },

      // the d-th root of a positive finite BN at p significant digits,
      // by Newton over divSig (the core's div counts decimal places,
      // which breaks on the huge exponents the specs carry)
      root: function (a, d, p, rm) {
        if (d === 1) return a.toDigits(p, rm);
        if (d === 2) return $BDH.sqrtAt(a, p, rm);
        var e = a.e, k = Math.floor(e / d);
        var seed = Number(a.shift(-e).times(new $BN(10).pow(e - k * d)).toFixed());
        var v = new $BN(String(Math.pow(seed, 1 / d))).shift(k);
        var dn = new $BN(d), dm1 = new $BN(d - 1);
        for (var it = 0; it < 8; it++) {
          var t = $BDH.divSig(a, v.pow(d - 1), p + 10, 4);
          if (!t.c) break;
          v = $BDH.divSig(v.times(dm1).plus(t), dn, p + 10, 4);
        }
        return v.toDigits(p, rm);
      },

      // x ** (p/q) for positive x: the q-th root of x**p
      fracPower: function (x, p, q, prec, rm) {
        var g = $BDH.gcd(p, q);
        p = p / g; q = q / g;
        var a = $BDH.powInt(x, p);
        return $BDH.root(a, q, prec, rm);
      },

      sqrtAt: function (x, p, rm) {
        // the core's own sqrt breaks on exponents far from zero (it
        // rounds to a negative number of significant digits); scale the
        // exponent into an even 10**k around the operand first
        var s = x.e % 2 === 0 ? x.e : x.e - 1;
        var y = x.shift(-s);
        var saved = $BN.config({ DECIMAL_PLACES: p + 12 });
        var r2;
        try { r2 = y.sqrt(); } finally { $BN.config(saved); }
        return r2.shift(Math.floor(s / 2)).toDigits(p, rm);
      },

      // ln over the [1,10) mantissa by square-root reduction:
      // ln m = 2**k * ln(m**(1/2**k)) with the atanh series
      // ln((1+z)/(1-z)) = 2(z + z^3/3 + z^5/5 + ...), |z| < 0.005
      lnRaw: function (m, g) {
        var saved = $BN.config({ DECIMAL_PLACES: g + 10, POW_PRECISION: 0 });
        try {
          var k = 0, y = m;
          var lim = new $BN('0.01');
          while (y.minus(1).abs().cmp(lim) > 0) { y = $BDH.sqrtAt(y, g + 8, 6); k++; }
          var z = y.minus(1).div(y.plus(1));
          var z2 = z.times(z);
          var term = z, sum = z, n = 1;
          var eps = new $BN('1e-' + (g + 5));
          for (;;) {
            term = term.times(z2);
            n += 2;
            var add = term.div(n);
            sum = sum.plus(add);
            if (add.abs().cmp(eps) < 0) break;
          }
          return sum.times(2).times(new $BN(2).pow(k));
        } finally { $BN.config(saved); }
      },

      ln: function (x, g) {
        if (x.s === null) return new $BN(NaN);
        if (x.s < 0) return new $BN(NaN);
        if (!x.c) return new $BN(1 / 0);
        if (!x.c[0]) return new $BN(-1 / 0);
        if (x.e === 0 && x.c.length === 1 && x.c[0] === 1) return new $BN(0);
        var r = $BDH.lnRaw(x.shift(-x.e), g);
        if (x.e !== 0) r = r.plus($BDH.lnRaw(new $BN(10), g).times(x.e));
        return r;
      },

      // exp by halving until the Taylor series converges fast, then
      // the same number of squarings
      exp: function (x, g) {
        if (x.s === null) return new $BN(NaN);
        if (!x.c) return x.s > 0 ? new $BN(1 / 0) : new $BN(0);
        if (!x.c[0]) return new $BN(1);
        var saved = $BN.config({ DECIMAL_PLACES: g + 10, POW_PRECISION: 0 });
        try {
          var k = 0, y = x;
          var lim = new $BN('0.01');
          while (y.abs().cmp(lim) > 0) { y = y.div(2); k++; }
          var term = new $BN(1), sum = new $BN(1), i = 1;
          var eps = new $BN('1e-' + (g + 5));
          for (;;) {
            term = term.times(y).div(i);
            i++;
            sum = sum.plus(term);
            if (term.abs().cmp(eps) < 0) break;
          }
          var r = sum;
          // keep the squarings bounded to significant digits: DECIMAL_
          // PLACES caps only the fractional part, and e**(large) lands
          // in the millions of integer digits otherwise
          for (var j = 0; j < k; j++) r = r.times(r).toDigits(g + 12, 4);
          return r;
        } finally { $BN.config(saved); }
      },

      // x**y for a non-Integer exponent: exp(y * ln x) at the MRI
      // division precision (power_spec tolerates be_close at 1E-46)
      powReal: function (x, y, p, rm) {
        // bound first: the result's decimal exponent (the answer is
        // Infinity or zero long before any series could run)
        var lx = x.e + Math.log10(+x.shift(-x.e).toFixed());
        var l = y.toNumber() * lx;
        if (!(Math.abs(l) < 1e9)) return l > 0 ? new $BN(1 / 0) : new $BN(0);
        var g = p + 12;
        return $BDH.exp($BDH.ln(x, g).times(y), g).toDigits(p, rm);
      },

      strHash: function (s) {
        var h = 0;
        for (var i = 0; i < s.length; i++) h = (Math.imul(h, 31) + s.charCodeAt(i)) | 0;
        return h;
      },

      group: function (str, n, fromRight) {
        if (!n || n <= 0) return str;
        var out = '', i, j;
        if (fromRight) {
          for (i = str.length; i > 0; i = j) {
            j = Math.max(0, i - n);
            out = str.slice(j, i) + (out ? ' ' + out : '');
          }
          return out;
        }
        for (i = 0; i < str.length; i += n) out += (i ? ' ' : '') + str.slice(i, i + n);
        return out;
      },

      // MRI's BigDecimal#to_s format: an optional '+' or ' ' sign flag,
      // an optional grouping width, an optional [eEfFwW] form. An
      // unrecognized character makes the whole format default. Zero
      // answers "0.0" whatever the form; NaN and Infinity render as
      // their own names.
      fmt: function (bn, format) {
        if (bn.isNaN()) return 'NaN';
        if (!bn.isFinite()) return (bn.s < 0 ? '-' : '') + 'Infinity';
        var s = format == null ? '' : String(format);
        var plus = 0, grp = 0, form = 'e', i = 0, ch, j;
        if (s.length) {
          ch = s.charAt(0);
          if (ch === '+') { plus = 1; i = 1; }
          else if (ch === ' ') { plus = 2; i = 1; }
          for (j = i; j < s.length && s.charAt(j) >= '0' && s.charAt(j) <= '9'; j++);
          if (j > i) { grp = parseInt(s.slice(i, j), 10); i = j; }
          if (i < s.length) {
            ch = s.charAt(i);
            if ('eEfFwW'.indexOf(ch) >= 0) form = (ch === 'f' || ch === 'F') ? 'f' : 'e';
            else if (ch !== ' ') { plus = 0; grp = 0; form = 'e'; }
          }
        }
        var sign = bn.s < 0 ? '-' : '';
        var prefix = sign || (plus === 1 ? '+' : plus === 2 ? ' ' : '');
        if (bn.isZero()) return prefix + '0.0';
        var digs = $BDH.digits(bn), e = bn.e, intp, frac;
        if (form === 'e')
          return prefix + '0.' + $BDH.group(digs, grp, false) + 'e' + (e + 1);
        if (e >= digs.length - 1) { intp = digs + '0'.repeat(e + 1 - digs.length); frac = ''; }
        else if (e >= 0) { intp = digs.slice(0, e + 1); frac = digs.slice(e + 1); }
        else { intp = '0'; frac = '0'.repeat(-e - 1) + digs; }
        return prefix + $BDH.group(intp, grp, true) + '.' +
          (frac ? $BDH.group(frac, grp, false) : '0');
      }
    };
    Opal.BDH = $BDH;
  }

  # MRI removed BigDecimal.new; Kernel#BigDecimal and #allocate are the
  # entry points (constants_spec pins respond_to?(:new) == false).
  class << self
    undef new
  end

  # The global precision limit (0: unlimited), the rounding mode and
  # the exception flag bits, per MRI. The limit, the mode and the flags
  # are mirrored into $BDH so the JS helpers can consult them.
  @limit = 0
  @round_mode = ROUND_HALF_UP
  @exception_flags = 0

  def self.limit(digits = nil)
    return @limit if digits.nil?
    digits = `Opal.coerce_to(digits, Opal.Integer, 'to_int')`
    raise ArgumentError, 'argument must be positive' if digits < 0
    old = @limit
    @limit = digits
    `Opal.BDH.limit = #{digits}`
    old
  end

  # get: the flag bits set on the current exception state; set: apply
  # the bits and answer the new masked state (MRI answers the masked
  # Integer both ways).
  def self.mode(mode, value = nil)
    if mode == ROUND_MODE
      unless value.nil?
        @round_mode = resolve_round_mode(value)
        `Opal.BDH.rmbn = Opal.BDH.rm(#{@round_mode})`
      end
      return @round_mode
    end
    unless value.nil?
      # MRI ignores a flag mask reaching outside the EXCEPTION_* bits
      if (mode & ~EXCEPTION_ALL) == 0
        if value
          @exception_flags |= mode
        else
          @exception_flags &= ~mode
        end
      end
      `Opal.BDH.flags = #{@exception_flags}`
    end
    @exception_flags & mode
  end

  def self.resolve_round_mode(value)
    if `typeof value === 'number'`
      unless [ROUND_UP, ROUND_DOWN, ROUND_HALF_UP, ROUND_HALF_DOWN,
        ROUND_CEILING, ROUND_FLOOR, ROUND_HALF_EVEN].include?(value)
        raise ArgumentError, "invalid rounding mode (#{value})"
      end
      return value
    end
    if value == true || value == false
      raise TypeError, "no implicit conversion of #{value} into Integer"
    end
    name = value.to_s
    mapped = {
      'up' => ROUND_UP, 'down' => ROUND_DOWN, 'truncate' => ROUND_DOWN,
      'half_up' => ROUND_HALF_UP, 'default' => ROUND_HALF_UP,
      'half_down' => ROUND_HALF_DOWN, 'ceil' => ROUND_CEILING,
      'ceiling' => ROUND_CEILING, 'floor' => ROUND_FLOOR,
      'half_even' => ROUND_HALF_EVEN, 'banker' => ROUND_HALF_EVEN,
      'even' => ROUND_HALF_EVEN
    }[name]
    return mapped if mapped
    raise ArgumentError, "invalid rounding mode (#{name})"
  end

  # Answers nil when the value cannot be parsed (Kernel#BigDecimal
  # then raises or answers nil per the exception: flag). A Rational
  # needs an explicit precision.
  def bd_parse(initial, digits)
    %x{
      var v = initial, bn = null, named = false;
      if (v == null || v === Opal.nil) return nil;
      if (v instanceof #{BigDecimal}) {
        bn = v.bignumber;
      } else if (typeof v === 'number' || v.$$is_number) {
        named = !isFinite(+v);
        if (!named && !Number.isInteger(+v)) {
          if (digits > 16)
            #{::Kernel.raise ::ArgumentError, "precision too large."};
          bn = $BDH.floatBn(+v);
          if (digits > 0) bn = bn.toDigits(digits, 6);
        } else {
          bn = $BDH.num(+v);
        }
      } else if (Opal.is_a(v, #{::Rational})) {
        if (digits <= 0)
          #{::Kernel.raise ::ArgumentError, "can't omit precision for a Rational."};
        bn = $BDH.ratbn(v, digits);
        named = !bn.isFinite();
      } else if (typeof v === 'string' || v.$$is_string ||
          (v['$to_str'] && !v['$to_str'].$$$stub)) {
        var str = typeof v === 'string' ? v : String(v['$to_str']());
        bn = $BDH.scan(str);
        if (bn === null) return nil;
        // only the NaN/Infinity words are "named" specials; a parsed
        // literal that overflowed the exponent range is not
        named = $BDH.scan_named;
      } else {
        #{::Kernel.raise ::TypeError, "can't convert #{initial.class} into BigDecimal"};
      }
      // a literal whose exponent overflowed the model answers Infinity,
      // and raises under the EXCEPTION_OVERFLOW flag (mode_spec pins it)
      if (!bn.isFinite() && !named && (Opal.BDH.flags & 1))
        Opal.$raise(Opal.FloatDomainError, 'exponent overflow');
      self.bignumber = bn;
      return self;
    }
  end

  # Fast construction from a bignumber.js instance.
  def self.wrap_bd(bn)
    bigdecimal = allocate
    bigdecimal.instance_variable_set(:@bignumber, bn)
    bigdecimal
  end

  # MRI's Float conversion keeps the shortest round-trip decimal; the
  # JS Number -> String conversion gives the same.
  def self.from_number(v)
    wrap_bd `Opal.BDH.floatBn(+v)`
  end

  def self.from_rational(rational)
    wrap_bd `Opal.BDH.ratbn(rational, 32)`
  end

  attr_reader :bignumber

  # ---- coercion: [coerced_other, self], MRI's rules ----

  def coerce(other)
    return [other, self] if BigDecimal === other
    if `typeof other === 'number' || other.$$is_number`
      return [BigDecimal.from_number(other), self]
    end
    if `Opal.is_a(other, #{::Rational})`
      return [BigDecimal.from_rational(other), self]
    end
    if other.respond_to?(:coerce)
      pair = Opal.to_a(other.coerce(self))
      unless pair && pair.length == 2
        raise TypeError, "#{coerce_name(other)} can't be coerced into BigDecimal"
      end
      pair = pair.map do |elem|
        next elem if BigDecimal === elem
        next BigDecimal.from_number(+elem) if `typeof elem === 'number' || elem.$$is_number`
        next BigDecimal.from_rational(elem) if `Opal.is_a(elem, #{::Rational})`
        raise TypeError, "#{coerce_name(other)} can't be coerced into BigDecimal"
      end
      return pair
    end
    raise TypeError, "#{coerce_name(other)} can't be coerced into BigDecimal"
  end

  # MRI names nil "nil" in that message, everything else by its class.
  private def coerce_name(other)
    other.nil? ? 'nil' : other.class
  end

  # The bignumber of an arithmetic operand, or nil when the caller must
  # run the coerce protocol instead.
  private def operand(other)
    return other.bignumber if BigDecimal === other
    return `Opal.BDH.floatBn(+other)` if `typeof other === 'number' || other.$$is_number`
    return `Opal.BDH.ratbn(other, 32)` if `Opal.is_a(other, #{::Rational})`
    `null`
  end

  private def coerced(other, mid, *args)
    pair = coerce(other)
    pair[0].send(mid, pair[1], *args)
  end

  # the digits argument of add/sub/mult/div: an Integer >= 0 (MRI
  # refuses nil with its own wording)
  private def precision_arg(digits)
    raise TypeError, 'no implicit conversion from nil to integer' if digits.nil?
    digits = `Opal.coerce_to(digits, Opal.Integer, 'to_int')`
    raise ArgumentError, 'negative precision' if digits < 0
    digits
  end

  # ---- arithmetic ----

  def +(other)
    bn = operand(other)
    return coerced(other, :+) if `bn == null`
    BigDecimal.wrap_bd `Opal.BDH.arith(self.bignumber, bn, 0, undefined)`
  end
  alias plus +

  def -(other)
    bn = operand(other)
    return coerced(other, :-) if `bn == null`
    BigDecimal.wrap_bd `Opal.BDH.arith(self.bignumber, bn, 1, undefined)`
  end
  alias minus -

  def *(other)
    bn = operand(other)
    return coerced(other, :*) if `bn == null`
    BigDecimal.wrap_bd `Opal.BDH.arith(self.bignumber, bn, 2, undefined)`
  end

  # add/sub/mult take a precision (0: the global limit)
  def add(other, digits = 0)
    digits = precision_arg(digits)
    bn = operand(other)
    return coerced(other, :add, digits) if `bn == null`
    BigDecimal.wrap_bd `Opal.BDH.arith(self.bignumber, bn, 0, #{digits})`
  end

  def sub(other, digits = 0)
    digits = precision_arg(digits)
    bn = operand(other)
    return coerced(other, :sub, digits) if `bn == null`
    BigDecimal.wrap_bd `Opal.BDH.arith(self.bignumber, bn, 1, #{digits})`
  end

  def mult(other, digits = 0)
    digits = precision_arg(digits)
    bn = operand(other)
    return coerced(other, :mult, digits) if `bn == null`
    BigDecimal.wrap_bd `Opal.BDH.arith(self.bignumber, bn, 2, #{digits})`
  end

  # division answers Infinity/NaN for a zero divisor (and raises
  # FloatDomainError only when EXCEPTION_ZERODIVIDE is set)
  def /(other)
    bn = operand(other)
    return coerced(other, :/) if `bn == null`
    check_zero_divide if `bn.c && !bn.c[0]`
    BigDecimal.wrap_bd `Opal.BDH.check(Opal.BDH.arith(self.bignumber, bn, 3, undefined))`
  end
  alias quo /

  # MRI's div tells "no precision given" (Integer quotient) from an
  # explicit one; a Ruby-level nil default could not, so use a sentinel
  UNSET_PRECISION = ::Object.new.freeze

  # one argument: the floored Integer quotient (a BigDecimal copy for
  # values past the Double horizon); with digits (0: the global limit):
  # the quotient BigDecimal, specials answering objects as / does
  def div(other, digits = UNSET_PRECISION)
    bn = operand(other)
    return coerced(other, :div, digits) if `bn == null`
    if digits.equal?(UNSET_PRECISION)
      if `self.bignumber.isNaN() || bn.isNaN()`
        raise FloatDomainError, "Computation results in 'NaN' (Not a Number)"
      end
      raise ZeroDivisionError, 'divided by 0' if `bn.c && !bn.c[0]`
      raise FloatDomainError, fde_message if `!self.bignumber.c`
      return 0 if `self.bignumber.isZero()`
      return `self.bignumber.s === bn.s ? 0 : -1` if `!bn.c`
      pair = `Opal.BDH.floorMod(self.bignumber, bn)`
      `Opal.BDH.intValue(pair[0])`
    else
      digits = precision_arg(digits)
      check_zero_divide if `bn.c && !bn.c[0]`
      BigDecimal.wrap_bd `Opal.BDH.check(Opal.BDH.arith(self.bignumber, bn, 3, #{digits}))`
    end
  end

  private def other_nan?(other)
    other.respond_to?(:nan?) && other.nan?
  end

  private def check_zero_divide
    return unless BigDecimal.mode(EXCEPTION_ZERODIVIDE) != 0
    raise FloatDomainError, 'Divide by zero'
  end

  # the FloatDomainError message MRI raises for a special receiver
  # (NaN keeps its "(Not a Number)" suffix)
  private def fde_message
    return "Computation results in 'NaN' (Not a Number)" if nan?
    `self.bignumber.s < 0 ? "Computation results in '-Infinity'" : "Computation results in 'Infinity'"`
  end

  # ---- modulo family ----

  # floored (divisor-sign) modulo
  def %(other)
    bn = operand(other)
    return coerced(other, :%) if `bn == null`
    BigDecimal.wrap_bd modulo_bn(bn)
  end
  alias modulo %

  private def modulo_bn(bn)
    raise ZeroDivisionError, 'divided by 0' if `bn.c && !bn.c[0]`
    return `Opal.BDH.bn(NaN)` if `self.bignumber.isNaN() || bn.isNaN() || !self.bignumber.c`
    if `!bn.c`
      # same signs keep the dividend, different signs answer the divisor
      same = `self.bignumber.s === bn.s`
      return same ? @bignumber : bn
    end
    `Opal.BDH.floorMod(self.bignumber, bn)[1]`
  end

  # truncated (dividend-sign) remainder
  def remainder(other)
    bn = operand(other)
    return coerced(other, :remainder) if `bn == null`
    BigDecimal.wrap_bd remainder_bn(bn)
  end

  private def remainder_bn(bn)
    raise ZeroDivisionError, 'divided by 0' if `bn.c && !bn.c[0]`
    return `Opal.BDH.bn(NaN)` if `self.bignumber.isNaN() || bn.isNaN() || !self.bignumber.c`
    return @bignumber if `!bn.c`
    `Opal.BDH.truncMod(self.bignumber, bn)[1]`
  end

  def divmod(other)
    bn = operand(other)
    return coerced(other, :divmod) if `bn == null`
    if `self.bignumber.isNaN() || bn.isNaN()`
      raise FloatDomainError, "Computation results in 'NaN' (Not a Number)"
    end
    raise ZeroDivisionError, 'divided by 0' if `bn.c && !bn.c[0]`
    raise FloatDomainError, fde_message if `!self.bignumber.c`
    if `!bn.c`
      return [-1, BigDecimal.wrap_bd(bn)] if `Opal.BDH.lt0(self.bignumber)`
      return [0, BigDecimal.wrap_bd(@bignumber)]
    end
    pair = `Opal.BDH.floorMod(self.bignumber, bn)`
    [`Opal.BDH.intValue(pair[0])`, BigDecimal.wrap_bd(`pair[1]`)]
  end

  # ---- power ----

  def **(other)
    bn = operand(other)
    return coerced(other, :**) if `bn == null`
    BigDecimal.wrap_bd power_bn(bn)
  end
  alias power **

  # Answers the power as a bignumber; ** wraps it.
  private def power_bn(y)
    return `Opal.BDH.bn(NaN)` if `self.bignumber.isNaN() || y.isNaN()`
    if `self.bignumber.isZero()`
      return `Opal.BDH.bn(1)` if `y.isZero()`
      return `Opal.BDH.bn(1/0)` if `y.s < 0`
      return @bignumber
    end
    if `!self.bignumber.c`
      # Infinity base: y zero answers 1, negative y underflows to 0, a
      # positive power keeps the base's sign for odd exponents
      return `Opal.BDH.bn(1)` if `y.isZero()`
      return `Opal.BDH.bn(0)` if `y.s < 0`
      odd_neg = `y.isInt() && self.bignumber.s < 0 && Math.abs(y.toNumber()) % 2 === 1`
      return @bignumber if odd_neg
      return `Opal.BDH.check(Opal.BDH.bn(1/0))`
    end
    if `!y.c`
      # Infinity exponent: |x| > 1 overflows, |x| < 1 underflows,
      # |x| == 1 answers 1
      return `Opal.BDH.bn(1)` if `self.bignumber.abs().cmp(1) === 0`
      return `Opal.BDH.check(self.bignumber.abs().cmp(1) > 0 ?
        Opal.BDH.bn(1/0) : Opal.BDH.bn(0))`
    end
    if `y.isInt() && Math.abs(y.e) < 16`
      return `Opal.BDH.check(Opal.BDH.powInt(self.bignumber, y.toNumber()))`
    end
    if `self.bignumber.s < 0`
      raise Math::DomainError, 'Computation results in complex number'
    end
    pair = `Opal.BDH.fraction(y)`
    if pair && pair[0] <= 1000000 && pair[1] <= 1000000
      return `Opal.BDH.check(Opal.BDH.fracPower(self.bignumber, pair[0], pair[1], Opal.BDH.prec(self.bignumber, y, null), Opal.BDH.rmbn))`
    end
    `Opal.BDH.check(Opal.BDH.powReal(self.bignumber, y, Opal.BDH.prec(self.bignumber, y, null), Opal.BDH.rmbn))`
  end

  # ---- conversions and predicates ----

  def to_s(format = '')
    raise TypeError, 'no implicit conversion from nil to integer' if format.nil?
    if `typeof format === 'number'`
      raise ArgumentError, 'argument must be positive' if format < 1
      format = `String(format)`
    end
    `Opal.str(Opal.BDH.fmt(self.bignumber, format), #{::Encoding::US_ASCII})`
  end

  # MRI does NOT dispatch #inspect through #to_s (a BigDecimal_spec
  # pin): it renders its own copy of the default form.
  def inspect
    `Opal.str(Opal.BDH.fmt(self.bignumber, ''), #{::Encoding::US_ASCII})`
  end

  def sign
    bn = @bignumber
    return SIGN_NaN if `bn.isNaN()`
    if `!bn.isFinite()`
      return `bn.s < 0 ? #{SIGN_NEGATIVE_INFINITE} : #{SIGN_POSITIVE_INFINITE}`
    end
    if `bn.isZero()`
      return `bn.s < 0 ? #{SIGN_NEGATIVE_ZERO} : #{SIGN_POSITIVE_ZERO}`
    end
    `bn.s < 0 ? #{SIGN_NEGATIVE_FINITE} : #{SIGN_POSITIVE_FINITE}`
  end

  def finite?
    `self.bignumber.isFinite()`
  end

  def infinite?
    bn = @bignumber
    return nil if `bn.isFinite() || bn.isNaN()`
    `bn.s < 0 ? -1 : 1`
  end

  def nan?
    `self.bignumber.isNaN()`
  end

  def zero?
    `self.bignumber.isZero()`
  end

  def nonzero?
    zero? ? nil : self
  end

  def abs
    BigDecimal.wrap_bd `self.bignumber.abs()`
  end

  def -@
    BigDecimal.wrap_bd `self.bignumber.neg()`
  end

  def +@
    self
  end

  # MRI's dup/clone answer self (dup_spec pins be_equal?)
  def dup
    self
  end
  alias clone dup

  # ---- comparisons ----

  def <=>(other)
    bn = operand(other)
    if `bn == null`
      return nil unless other.respond_to?(:coerce)
      begin
        pair = coerce(other)
      rescue TypeError
        return nil
      end
      r = `pair[0].bignumber.cmp(pair[1].bignumber)`
      return nil if `r === null`
      return r
    end
    r = `self.bignumber.cmp(bn)`
    return nil if `r === null`
    return r
  end

  def ==(other)
    c = self <=> other
    return false if c.nil?
    c == 0
  end
  alias eql? ==
  alias === ==

  # NaN answers false for every ordered comparison (bignumber.cmp
  # answers null); a non-coercible other raises.
  def >(other)
    return false if nan? || other_nan?(other)
    c = self <=> other
    raise ArgumentError, "comparison of BigDecimal with #{other.class} failed" if c.nil?
    c > 0
  end

  def <(other)
    return false if nan? || other_nan?(other)
    c = self <=> other
    raise ArgumentError, "comparison of BigDecimal with #{other.class} failed" if c.nil?
    c < 0
  end

  def >=(other)
    return false if nan? || other_nan?(other)
    c = self <=> other
    raise ArgumentError, "comparison of BigDecimal with #{other.class} failed" if c.nil?
    c >= 0
  end

  def <=(other)
    return false if nan? || other_nan?(other)
    c = self <=> other
    raise ArgumentError, "comparison of BigDecimal with #{other.class} failed" if c.nil?
    c <= 0
  end

  # value hash over the normalized digits and exponent, with the sign
  # of zero kept (hash_spec pins BigDecimal('-0').hash differs); NaN
  # and each Infinity sign hash consistently.
  def hash
    bn = @bignumber
    if `bn.isNaN()`
      return -1_000_003
    elsif `!bn.isFinite()`
      return `bn.s < 0 ? -1000002 : -1000001`
    elsif `bn.isZero()`
      return `bn.s < 0 ? -1000000 : 999999`
    end
    `Opal.BDH.strHash(Opal.BDH.digits(self.bignumber) + 'e' + self.bignumber.e)`
  end

  # ---- decimal model accessors ----

  # [sign, significant-digits string, base, exponent], the exponent in
  # the "0.DDD * 10**exponent" form; specials answer their name.
  def split
    bn = @bignumber
    if `bn.isNaN()`
      [SIGN_NaN, 'NaN', 10, 0]
    elsif `!bn.isFinite()`
      [`bn.s < 0 ? -1 : 1`, 'Infinity', 10, 0]
    elsif `bn.isZero()`
      [`bn.s < 0 ? -1 : 1`, '0', 10, 0]
    else
      [`bn.s < 0 ? -1 : 1`, `Opal.BDH.digits(self.bignumber)`, 10, `bn.e + 1`]
    end
  end

  def exponent
    bn = @bignumber
    return 0 if `bn.isNaN() || !bn.isFinite() || bn.isZero()`
    `bn.e + 1`
  end

  # [precision, scale]: the digits of the fully written form and the
  # digits after the decimal point (bigdecimal 3.2's model; NaN,
  # Infinity and zero answer [0, 0]).
  def precision_scale
    bn = @bignumber
    return [0, 0] if `bn.isNaN() || !bn.isFinite() || bn.isZero()`
    e = `bn.e`
    scale = `Opal.BDH.digits(self.bignumber).length` - 1 - e
    scale = 0 if scale < 0
    [(e >= 0 ? e + 1 : 0) + scale, scale]
  end

  def precision
    precision_scale[0]
  end

  def scale
    precision_scale[1]
  end

  # ---- rounding family ----

  # round(n = 0, mode = nil, half:): with n > 0 or an explicit rounding
  # mode the answer is a BigDecimal; otherwise an Integer (Opal has no
  # bignum, so huge values answer a BigDecimal copy). The mode
  # defaults to the global ROUND_MODE.
  def round(n = 0, mode = nil, half: nil)
    explicit = !mode.nil? || !half.nil?
    rm = if !mode.nil?
      BigDecimal.resolve_round_mode(mode)
    elsif explicit
      BigDecimal.resolve_round_mode(half)
    else
      BigDecimal.mode(ROUND_MODE)
    end
    bnrm = `Opal.BDH.rm(#{rm})`
    if explicit || n > 0
      BigDecimal.wrap_bd `Opal.BDH.roundDP(self.bignumber, #{n}, #{bnrm})`
    else
      if `!self.bignumber.isFinite()`
        raise FloatDomainError, fde_message
      end
      `Opal.BDH.intValue(Opal.BDH.roundDP(self.bignumber, #{n}, #{bnrm}))`
    end
  end

  # ceil/floor/truncate: no argument answers the Integer value (an
  # Infinity/NaN receiver raises); any explicit argument answers the
  # BigDecimal rounded/floored to that power of ten
  def ceil(n = nil)
    # bignumber.js ROUND_CEIL
    return BigDecimal.wrap_bd `Opal.BDH.roundDP(self.bignumber, #{n}, 2)` unless n.nil?
    int_answer `self.bignumber.ceil()`
  end

  def floor(n = nil)
    # bignumber.js ROUND_FLOOR
    return BigDecimal.wrap_bd `Opal.BDH.roundDP(self.bignumber, #{n}, 3)` unless n.nil?
    int_answer `self.bignumber.floor()`
  end

  def truncate(n = nil)
    # bignumber.js ROUND_DOWN truncates toward zero, as MRI does
    return BigDecimal.wrap_bd `Opal.BDH.roundDP(self.bignumber, #{n}, 1)` unless n.nil?
    int_answer `self.bignumber.trunc()`
  end
  alias trunc truncate

  private def int_answer(bn)
    if `!self.bignumber.isFinite()`
      raise FloatDomainError, fde_message
    end
    `Opal.BDH.intValue(bn)`
  end

  # the truncated value, always a BigDecimal (fix_spec pins the type);
  # specials pass through
  def fix
    BigDecimal.wrap_bd `self.bignumber.trunc()`
  end

  # the signed fractional part: self - fix; specials pass through, and
  # a zero answer keeps the receiver's sign (frac(-0) is -0)
  def frac
    return BigDecimal.wrap_bd(@bignumber) if `!self.bignumber.isFinite()`
    BigDecimal.wrap_bd `Opal.BDH.minusTrunc(self.bignumber)`
  end

  # sqrt(precision); precision 0 answers double_fig digits
  def sqrt(precision)
    precision = `Opal.coerce_to(precision, Opal.Integer, 'to_int')`
    raise ArgumentError, 'Negative precision for sqrt' if precision < 0
    if `self.bignumber.isNaN()`
      raise FloatDomainError, "sqrt of 'NaN'(Not a Number)"
    elsif `self.bignumber.s < 0 && !self.bignumber.isZero()`
      raise FloatDomainError, 'sqrt of negative value'
    end
    return BigDecimal.wrap_bd(@bignumber) if `!self.bignumber.isFinite() || self.bignumber.isZero()`
    precision = 16 if precision == 0
    BigDecimal.wrap_bd `Opal.BDH.sqrtAt(self.bignumber, #{precision}, Opal.BDH.rmbn)`
  end

  def to_f
    bn = @bignumber
    return -0.0 if `bn.isZero() && bn.s < 0`
    `bn.toNumber()`
  end

  def to_i
    if `!self.bignumber.isFinite()`
      raise FloatDomainError, fde_message
    end
    `Opal.BDH.intNum(self.bignumber.trunc())`
  end
  alias to_int to_i

  # a Rational over the decimal expansion; NaN and Infinity raise.
  # Opal's Integer is a Double, so bignum digit runs answer their
  # nearest Double (to_r_spec's expectations are those Doubles); the
  # Rational() reduction is skipped there — a gcd over Doubles is
  # meaningless — and the slots are filled directly.
  def to_r
    if `!self.bignumber.isFinite()`
      raise FloatDomainError, fde_message
    end
    return Rational(0, 1) if zero?
    s = `Opal.BDH.digits(self.bignumber)`
    k = s.length - 1 - `self.bignumber.e`
    num_s = k <= 0 ? s + '0' * (-k) : s
    den_s = k > 0 ? '1' + '0' * k : '1'
    num = `Number(num_s)`
    den = `Number(den_s)`
    if `num <= 9007199254740991 && den <= 9007199254740991`
      rational = Rational(num, den)
      return `self.bignumber.s < 0` ? -rational : rational
    end
    rational = Rational.allocate
    rational.instance_variable_set(:@num, `self.bignumber.s < 0` ? -num : num)
    rational.instance_variable_set(:@den, den)
    rational
  end

  # created last: they need the parser methods defined above
  NAN = BigDecimal('NaN')
  INFINITY = BigDecimal('Infinity')
end

# CRuby's BigMath (shipped with bigdecimal): log and exp answer a
# BigDecimal with at least precision significant digits.
module BigMath
  def self.log(value, precision)
    precision = `Opal.coerce_to(precision, Opal.Integer, 'to_int')`
    raise ArgumentError, 'precision must be positive' if precision <= 0
    bn = to_bn(value, precision + 10)
    if `bn.s < 0 && !!bn.c && bn.c[0]`
      raise Math::DomainError, 'Negative argument for log'
    end
    BigDecimal.wrap_bd `Opal.BDH.ln(bn, #{precision + 10}).toDigits(#{precision}, Opal.BDH.rmbn)`
  end

  def self.exp(value, precision)
    precision = `Opal.coerce_to(precision, Opal.Integer, 'to_int')`
    raise ArgumentError, 'precision must be positive' if precision <= 0
    bn = to_bn(value, precision + 10)
    BigDecimal.wrap_bd `Opal.BDH.exp(bn, #{precision + 10}).toDigits(#{precision}, Opal.BDH.rmbn)`
  end

  def self.to_bn(value, guard)
    return value.bignumber if BigDecimal === value
    return `Opal.BDH.floatBn(+value)` if `typeof value === 'number' || value.$$is_number`
    return `Opal.BDH.ratbn(value, #{guard})` if `Opal.is_a(value, #{::Rational})`
    BigDecimal(value).bignumber
  end
end

# MRI's bigdecimal patches Integer#coerce and Float#coerce for a
# BigDecimal argument: the pair comes back as Floats (core_spec pins
# it). Opal's Integer and Float share Number's prototype, so the
# Number-level method is wrapped once, keeping the original behavior
# for every other argument.
class Number
  __number_coerce__ = ::Number.instance_method(:coerce)
  define_method :coerce do |other|
    next [other.to_f, to_f] if BigDecimal === other
    __number_coerce__.bind_call(self, other)
  end
end
