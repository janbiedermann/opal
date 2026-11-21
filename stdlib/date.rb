# backtick_javascript: true

require 'forwardable'
require 'date/infinity'
require 'time'

class Date
  include Comparable
  extend Forwardable

  # CRuby's Date::Error (date_core.c defines it under ArgumentError)
  class Error < ::ArgumentError; end

  JULIAN          = Infinity.new
  GREGORIAN       = -Infinity.new
  ITALY           = 2_299_161 # 1582-10-15
  ENGLAND         = 2_361_222 # 1752-09-14
  MONTHNAMES      = ([nil] + %w[January February March April May June July August September October November December]).freeze
  ABBR_MONTHNAMES = %w[jan feb mar apr may jun jul aug sep oct nov dec].freeze
  DAYNAMES        = %w[Sunday Monday Tuesday Wednesday Thursday Friday Saturday].freeze
  ABBR_DAYNAMES   = %w[Sun Mon Tue Wed Thu Fri Sat].freeze

  # The Julian Day core of CRuby's date_core.c (the c_* family): civil,
  # commercial and ordinal conversions with their round-trip validation,
  # the floor-mod semantics, and the zone helper of the date_parse.c
  # fragment callbacks. The bundle is published as Opal.dateJd so
  # date/date_time.rb's x-strings (another compiled scope) can reach it.
  %x{
    function jsd_to_sg(sg) {
      if (typeof sg === "number") return sg;
      if (sg != null && typeof sg.d === "number") return sg.d > 0 ? Infinity : (sg.d < 0 ? -Infinity : NaN);
      return NaN;
    }
    function jsd_int(x) {
      if (typeof x === "number") return Math.trunc(x);
      if (x != null && x.$$is_rational) { var v = Number(x); if (isFinite(v)) return Math.trunc(v); }
      return NaN;
    }
    function jsd_mod(n, d) { n %= d; if (n < 0) n += d; return n; }
    function jsd_div(n, d) { return Math.floor(n / d); }
    function jsd_num(v) { return v == null ? null : (typeof v === "number" ? v : Number(v)); }
    function jsd_comp69(y) { return y >= 69 ? y + 1900 : y + 2000; }
    function jsd_comp50(y) { return y >= 50 ? y + 1900 : y + 2000; }
    function jsd_valid_start(sg) {
      if (isNaN(sg)) return false;
      if (sg === Infinity || sg === -Infinity) return true;
      return sg >= 2298874 && sg <= 2426355;
    }
    function jsd_civil_to_jd(y, m, d, sg) {
      if (m <= 2) { y -= 1; m += 12; }
      var a = Math.floor(y / 100);
      var b = 2 - a + Math.floor(a / 4);
      var jd = Math.floor(365.25 * (y + 4716)) + Math.floor(30.6001 * (m + 1)) + d + b - 1524;
      if (jd < sg) jd -= b;
      return jd;
    }
    function jsd_jd_to_civil(jd, sg) {
      var a;
      if (jd < sg) a = jd;
      else {
        var x = Math.floor((jd - 1867216.25) / 36524.25);
        a = jd + 1 + x - Math.floor(x / 4);
      }
      var b = a + 1524;
      var c = Math.floor((b - 122.1) / 365.25);
      var d = Math.floor(365.25 * c);
      var e = Math.floor((b - d) / 30.6001);
      var dom = b - d - Math.floor(30.6001 * e);
      var y, m;
      if (e <= 13) { m = e - 1; y = c - 4716; }
      else { m = e - 13; y = c - 4715; }
      return [y, m, dom];
    }
    function jsd_find_ldom_jd(y, m, sg) {
      for (var i = 0; i < 30; i++) {
        var d = 31 - i;
        var jd = jsd_civil_to_jd(y, m, d, sg);
        var t = jsd_jd_to_civil(jd, sg);
        if (t[0] === y && t[1] === m && t[2] === d) return jd;
      }
      return null;
    }
    function jsd_find_fdoy_jd(y, sg) {
      for (var d = 1; d < 31; d++) {
        var jd = jsd_civil_to_jd(y, 1, d, sg);
        var t = jsd_jd_to_civil(jd, sg);
        if (t[0] === y && t[1] === 1 && t[2] === d) return jd;
      }
      return null;
    }
    function jsd_find_ldoy_jd(y, sg) {
      for (var i = 0; i < 30; i++) {
        var d = 31 - i;
        var jd = jsd_civil_to_jd(y, 12, d, sg);
        var t = jsd_jd_to_civil(jd, sg);
        if (t[0] === y && t[1] === 12 && t[2] === d) return jd;
      }
      return null;
    }
    function jsd_valid_civil(y, m, d, sg) {
      y = jsd_int(y); m = jsd_int(m); d = jsd_int(d); sg = jsd_to_sg(sg);
      if (isNaN(y) || isNaN(m) || isNaN(d) || isNaN(sg)) return null;
      if (m < 0) m += 13;
      if (m < 1 || m > 12) return null;
      if (d < 0) {
        var last = jsd_find_ldom_jd(y, m, sg);
        if (last === null) return null;
        var t = jsd_jd_to_civil(last + d + 1, sg);
        if (t[0] !== y || t[1] !== m) return null;
        d = t[2];
      }
      var jd = jsd_civil_to_jd(y, m, d, sg);
      var rt = jsd_jd_to_civil(jd, sg);
      if (rt[0] !== y || rt[1] !== m || rt[2] !== d) return null;
      return [y, m, d, jd];
    }
    function jsd_commercial_to_jd(y, w, d, sg) {
      var fdoy = jsd_find_fdoy_jd(y, sg);
      if (fdoy === null) return NaN;
      fdoy += 3;
      return (fdoy - jsd_mod(fdoy, 7)) + 7 * (w - 1) + (d - 1);
    }
    function jsd_jd_to_commercial(jd, sg) {
      var a = jsd_jd_to_civil(jd - 3, sg)[0];
      var rjd2, cwyear;
      var next = jsd_commercial_to_jd(a + 1, 1, 1, sg);
      if (jd >= next) { cwyear = a + 1; rjd2 = next; }
      else { rjd2 = jsd_commercial_to_jd(a, 1, 1, sg); cwyear = a; }
      var w = 1 + jsd_div(jd - rjd2, 7);
      var d = jsd_mod(jd + 1, 7);
      if (d === 0) d = 7;
      return [cwyear, w, d];
    }
    function jsd_valid_commercial(y, w, d, sg) {
      y = jsd_int(y); w = jsd_int(w); d = jsd_int(d); sg = jsd_to_sg(sg);
      if (isNaN(y) || isNaN(w) || isNaN(d) || isNaN(sg)) return null;
      if (d < 0) d += 8;
      if (w < 0) {
        var rjd2 = jsd_commercial_to_jd(y + 1, 1, 1, sg);
        if (isNaN(rjd2)) return null;
        var t = jsd_jd_to_commercial(rjd2 + w * 7, sg);
        if (t[0] !== y) return null;
        w = t[1];
      }
      var jd = jsd_commercial_to_jd(y, w, d, sg);
      if (isNaN(jd)) return null;
      var rt = jsd_jd_to_commercial(jd, sg);
      if (rt[0] !== y || rt[1] !== w || rt[2] !== d) return null;
      return [y, w, d, jd];
    }
    // c_weeknum_to_jd / c_jd_to_weeknum / c_valid_weeknum_p: the %U/%W
    // week-number style (f=0 weeks start Sunday, f=1 Monday)
    function jsd_weeknum_to_jd(y, w, d, f, sg) {
      var fdoy = jsd_find_fdoy_jd(y, sg);
      if (fdoy === null) return NaN;
      fdoy += 6;
      return (fdoy - jsd_mod((fdoy - f) + 1, 7) - 7) + 7 * w + d;
    }
    function jsd_jd_to_weeknum(jd, f, sg) {
      var y = jsd_jd_to_civil(jd, sg)[0];
      var fdoy = jsd_find_fdoy_jd(y, sg);
      if (fdoy === null) return [NaN, NaN, NaN];
      fdoy += 6;
      var j = jd - (fdoy - jsd_mod(fdoy - f + 1, 7)) + 7;
      return [y, jsd_div(j, 7), jsd_mod(j, 7)];
    }
    function jsd_valid_weeknum(y, w, d, f, sg) {
      y = jsd_int(y); w = jsd_int(w); d = jsd_int(d); sg = jsd_to_sg(sg);
      if (isNaN(y) || isNaN(w) || isNaN(d) || isNaN(sg)) return null;
      if (d < 0) d += 7;
      if (w < 0) {
        var back = jsd_weeknum_to_jd(y + 1, 1, f, f, sg);
        if (isNaN(back)) return null;
        var t = jsd_jd_to_weeknum(back + w * 7, f, sg);
        if (t[0] !== y) return null;
        w = t[1];
      }
      var jd = jsd_weeknum_to_jd(y, w, d, f, sg);
      if (isNaN(jd)) return null;
      var rt = jsd_jd_to_weeknum(jd, f, sg);
      if (y !== rt[0] || w !== rt[1] || d !== rt[2]) return null;
      return jd;
    }
    function jsd_ordinal_to_jd(y, d, sg) {
      var fdoy = jsd_find_fdoy_jd(y, sg);
      if (fdoy === null) return NaN;
      return fdoy + d - 1;
    }
    function jsd_jd_to_ordinal(jd, sg) {
      var civ = jsd_jd_to_civil(jd, sg);
      var fdoy = jsd_find_fdoy_jd(civ[0], sg);
      return [civ[0], jd - fdoy + 1];
    }
    function jsd_valid_ordinal(y, d, sg) {
      y = jsd_int(y); d = jsd_int(d); sg = jsd_to_sg(sg);
      if (isNaN(y) || isNaN(d) || isNaN(sg)) return null;
      if (d < 0) {
        var last = jsd_find_ldoy_jd(y, sg);
        if (last === null) return null;
        var t = jsd_jd_to_ordinal(last + d + 1, sg);
        if (t[0] !== y) return null;
        d = t[1];
      }
      var jd = jsd_ordinal_to_jd(y, d, sg);
      if (isNaN(jd)) return null;
      var rt = jsd_jd_to_ordinal(jd, sg);
      if (rt[0] !== y || rt[1] !== d) return null;
      return [y, d, jd];
    }
    function jsd_date_from_civil(y, m, d) {
      var dt = new Date(y, m - 1, d);
      dt.setFullYear(y, m - 1, d);
      return dt;
    }
    function jsd_date_from_jd(jd, sg) {
      sg = jsd_to_sg(sg);
      var c = jsd_jd_to_civil(jd, sg);
      return jsd_date_from_civil(c[0], c[1], c[2]);
    }
    // rt_complete_frags + rt__valid_date_frags_p of date_core.c.
    // The group holding the most present keys completes: its keys before
    // the first present one answer today's values (a Date's, so hour/min/
    // sec would answer 0), the trailing ones fall back to their defaults.
    function jsd_complete_frags(h) {
      function ref(k) { return h[k] == null ? null : h[k]; }
      var groups = [
        ["time", ["hour", "min", "sec"]],
        [null, ["jd"]],
        ["ordinal", ["year", "yday", "hour", "min", "sec"]],
        ["civil", ["year", "mon", "mday", "hour", "min", "sec"]],
        ["commercial", ["cwyear", "cweek", "cwday", "hour", "min", "sec"]],
        ["wday", ["wday", "hour", "min", "sec"]],
        ["wnum0", ["year", "wnum0", "wday", "hour", "min", "sec"]],
        ["wnum1", ["year", "wnum1", "wday", "hour", "min", "sec"]],
        [null, ["cwyear", "cweek", "wday", "hour", "min", "sec"]],
        [null, ["year", "wnum0", "cwday", "hour", "min", "sec"]],
        [null, ["year", "wnum1", "cwday", "hour", "min", "sec"]]
      ];
      var best = null, bestN = 0, i, j, g, n, k, name;
      for (i = 0; i < groups.length; i++) {
        g = groups[i]; n = 0;
        for (j = 0; j < g[1].length; j++) if (ref(g[1][j]) !== null) n++;
        if (n > bestN) { bestN = n; best = g; }
      }
      var today = null;
      function todayJd() {
        if (today === null) today = jsd_civil_to_jd(new Date().getFullYear(), new Date().getMonth() + 1, new Date().getDate(), 2299161);
        return today;
      }
      if (bestN > 0 && best[1].length > bestN) {
        k = best[0];
        if (k === "ordinal") {
          if (ref("year") === null) h.year = jsd_jd_to_civil(todayJd(), 2299161)[0];
          if (ref("yday") === null) h.yday = 1;
        }
        else if (k === "wday") {
          // (the bare-weekday group: jd = today - today's wday + wday)
          var tw = jsd_jd_to_weeknum(todayJd(), 0, 2299161);
          h.jd = todayJd() - tw[2] + ref("wday");
        }
        else {
          var tj = todayJd();
          var tc = jsd_jd_to_commercial(tj, 2299161);
          var twd = jsd_jd_to_civil(tj, 2299161);
          for (j = 0; j < best[1].length; j++) {
            name = best[1][j];
            if (ref(name) !== null) break;
            if (name === "year") h.year = twd[0];
            else if (name === "mon") h.mon = twd[1];
            else if (name === "mday") h.mday = twd[2];
            else if (name === "cwyear") h.cwyear = tc[0];
            else if (name === "cweek") h.cweek = tc[1];
            else if (name === "cwday") h.cwday = tc[2];
            else if (name === "wday") h.wday = jsd_jd_to_weeknum(tj, 0, 2299161)[2];
            else if (name === "wnum0") h.wnum0 = jsd_jd_to_weeknum(tj, 0, 2299161)[1];
            else if (name === "wnum1") h.wnum1 = jsd_jd_to_weeknum(tj, 1, 2299161)[1];
            else h[name] = 0;
          }
          if (k === "civil") {
            if (ref("mon") === null) h.mon = 1;
            if (ref("mday") === null) h.mday = 1;
          }
          else if (k === "commercial") {
            if (ref("cweek") === null) h.cweek = 1;
            if (ref("cwday") === null) h.cwday = 1;
          }
          else if (k === "wnum0") {
            if (ref("wnum0") === null) h.wnum0 = 0;
            if (ref("wday") === null) h.wday = 0;
          }
          else if (k === "wnum1") {
            if (ref("wnum1") === null) h.wnum1 = 0;
            if (ref("wday") === null) h.wday = 1;
          }
        }
      }
      // (the time group of Date/DateTime: a bare clock answers today)
      if (k === "time" && ref("jd") === null) h.jd = todayJd();
      if (h.hour == null) h.hour = 0;
      if (h.min == null) h.min = 0;
      if (h.sec == null) h.sec = 0;
      else if (h.sec > 59) h.sec = 59;
    }
    function jsd_frags_to_jd(h, sg) {
      jsd_complete_frags(h);
      function ref(k) { return h[k] == null ? null : h[k]; }
      var jd, r, wd;
      if (ref("jd") !== null) { jd = jsd_int(ref("jd")); return isNaN(jd) ? null : jd; }
      if (ref("yday") !== null && ref("year") !== null) {
        r = jsd_valid_ordinal(ref("year"), ref("yday"), sg);
        if (r) return r[2];
      }
      if (ref("mday") !== null && ref("mon") !== null && ref("year") !== null) {
        r = jsd_valid_civil(ref("year"), ref("mon"), ref("mday"), sg);
        if (r) return r[3];
      }
      var wday = ref("cwday");
      if (wday === null) { wday = ref("wday"); if (wday !== null && wday === 0) wday = 7; }
      if (wday !== null && ref("cweek") !== null && ref("cwyear") !== null) {
        r = jsd_valid_commercial(ref("cwyear"), ref("cweek"), wday, sg);
        if (r) return r[3];
      }
      // (%U: weeks starting Sunday)
      wday = ref("wday");
      if (wday === null) { wday = ref("cwday"); if (wday !== null && wday === 7) wday = 0; }
      if (wday !== null && ref("wnum0") !== null && ref("year") !== null) {
        jd = jsd_valid_weeknum(ref("year"), ref("wnum0"), wday, 0, sg);
        if (jd !== null) return jd;
      }
      // (%W: weeks starting Monday)
      wday = ref("wday");
      if (wday === null) wday = ref("cwday");
      if (wday !== null) wday = jsd_mod(wday - 1, 7);
      if (wday !== null && ref("wnum1") !== null && ref("year") !== null) {
        jd = jsd_valid_weeknum(ref("year"), ref("wnum1"), wday, 1, sg);
        if (jd !== null) return jd;
      }
      return null;
    }
    // date_zone_to_diff's numeric and common-zone subset (the full zonetab
    // of date_parse.c is not vendored); unrecognised zones answer null
    function jsd_zone_to_diff(z) {
      if (z == null) return null;
      var m = z.match(/^([+-])(\d{1,2}):?(\d{2})?(?::?(\d{2}))?$/);
      if (m)
        return (m[1] === "-" ? -1 : 1) * (Number(m[2]) * 3600 + (m[3] ? Number(m[3]) * 60 : 0) + (m[4] ? Number(m[4]) : 0));
      m = z.match(/^([+-])(\d{1,2})[,.](\d+)$/);
      if (m)
        return (m[1] === "-" ? -1 : 1) * Math.round(Number(m[2]) * 3600 + Number("0." + m[3]) * 3600);
      var names = { ut: 0, utc: 0, gmt: 0, z: 0, est: -18000, edt: -14400, cst: -21600, cdt: -18000, mst: -25200, mdt: -21600, pst: -28800, pdt: -25200 };
      var key = z.toLowerCase().replace(/\s+(standard|daylight|time)\b/g, "").replace(/\s+dst\b/g, "").trim();
      return Object.prototype.hasOwnProperty.call(names, key) ? names[key] : null;
    }
    // date__strptime of date_strptime.c: the directive scanner behind
    // Date._strptime / Date.strptime. Fragments answer a plain object (nil
    // when the string does not match); the E/O folds, the %:z colons, the
    // meridiem fix-up and the _cent fold of %C/%y/%g are CRuby's.
    var jsd_sp_fail = {};
    function jsd_strptime(str, fmt) {
      var h = {}, scanTo = 0;
      function set(k, v) { h[k] = v; }
      function absent(k) { return h[k] === undefined; }
      function scan(s, si, f) {
        var fl = f.length, fi = 0;
        scanTo = si;
        function rd(width) {
          var l = 0, n = 0, cc;
          while (si < s.length && l < width) {
            cc = s.charCodeAt(si);
            if (cc < 48 || cc > 57) break;
            n = n * 10 + (cc - 48); si += 1; l += 1;
          }
          if (l === 0) throw jsd_sp_fail;
          scanTo = si;
          return n;
        }
        function numPat() {
          var c = f.charAt(fi + 1);
          if (!c) return false;
          if (c >= "0" && c <= "9") return true;
          if (c === "%") {
            c = f.charAt(fi + 2);
            if (c === "E" || c === "O") c = f.charAt(fi + 3);
            if (!c) return false;
            return "CDdeFGgHIjkLlMmNQRrSsTUuVvWwXxYy".indexOf(c) >= 0 || (c >= "0" && c <= "9");
          }
          return false;
        }
        function wordMatch(list, key, base) {
          for (var i = 0; i < list.length; i++) {
            var w = list[i], lw = w.toLowerCase();
            if (s.length - si >= w.length && s.substr(si, w.length).toLowerCase() === lw) {
              si += w.length; set(key, i + base); scanTo = si; return;
            }
            if (s.length - si >= 3 && s.substr(si, 3).toLowerCase() === lw.slice(0, 3)) {
              si += 3; set(key, i + base); scanTo = si; return;
            }
          }
          throw jsd_sp_fail;
        }
        function recur(sub) { si = scan(s, si, sub); }
        function optSign() {
          var c = s.charAt(si);
          if (c === "+" || c === "-") { si++; return c === "-" ? -1 : 1; }
          return 1;
        }
        while (fi < fl) {
          if (f.charAt(fi) === " " || /[\t\n\r\f\v]/.test(f.charAt(fi))) {
            while (si < s.length && (s.charAt(si) === " " || /[\t\n\r\f\v]/.test(s.charAt(si)))) si++;
            fi++;
            while (fi < fl && (f.charAt(fi) === " " || /[\t\n\r\f\v]/.test(f.charAt(fi)))) fi++;
            scanTo = si;
            continue;
          }
          if (si >= s.length) throw jsd_sp_fail;
          if (f.charAt(fi) !== "%") {
            if (s.charAt(si) !== f.charAt(fi)) throw jsd_sp_fail;
            si++; fi++; scanTo = si;
            continue;
          }
          fi++;
          var d = f.charAt(fi);
          if (d === "E" && "cCxXyY".indexOf(f.charAt(fi + 1)) >= 0) { fi++; d = f.charAt(fi); }
          else if (d === "O" && "deHImMSuUVwWy".indexOf(f.charAt(fi + 1)) >= 0) { fi++; d = f.charAt(fi); }
          else if (d === ":") {
            var ci = fi;
            while (ci < fl && f.charAt(ci) === ":" && ci - fi < 2) ci++;
            if (f.charAt(ci) === "z") { fi = ci; d = "z"; }
            else throw jsd_sp_fail;
          }
          else if (d === "E" || d === "O") {
            // (an unknown fold answers the literal '%' + the letter)
            if (s.charAt(si) !== "%") throw jsd_sp_fail;
            si++; scanTo = si;
            continue;
          }
          switch (d) {
          case "A": case "a":
            wordMatch(["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"], "wday", 0);
            break;
          case "B": case "b": case "h":
            wordMatch(["January", "February", "March", "April", "May", "June", "July", "August",
              "September", "October", "November", "December"], "mon", 1);
            break;
          case "C":
            set("_cent", numPat() ? rd(2) : rd(Infinity));
            break;
          case "c":
            recur("%a %b %e %H:%M:%S %Y");
            break;
          case "D": case "x":
            recur("%m/%d/%y");
            break;
          case "d": case "e":
            var nd = s.charAt(si) === " " ? (si++, rd(1)) : rd(2);
            if (!(nd >= 1 && nd <= 31)) throw jsd_sp_fail;
            set("mday", nd);
            break;
          case "F":
            recur("%Y-%m-%d");
            break;
          case "G":
            set("cwyear", numPat() ? rd(4) : rd(Infinity));
            break;
          case "g":
            var ng = rd(2);
            if (!(ng >= 0 && ng <= 99)) throw jsd_sp_fail;
            set("cwyear", ng);
            if (absent("_cent")) set("_cent", ng >= 69 ? 19 : 20);
            break;
          case "H": case "k":
            var nh = s.charAt(si) === " " ? (si++, rd(1)) : rd(2);
            if (!(nh >= 0 && nh <= 24)) throw jsd_sp_fail;
            set("hour", nh);
            break;
          case "I": case "l":
            var ni = s.charAt(si) === " " ? (si++, rd(1)) : rd(2);
            if (!(ni >= 1 && ni <= 12)) throw jsd_sp_fail;
            set("hour", ni);
            break;
          case "j":
            var nj = rd(3);
            if (!(nj >= 1 && nj <= 366)) throw jsd_sp_fail;
            set("yday", nj);
            break;
          case "L": case "N": {
            var sn = optSign(), osi = si;
            var nn = numPat() ? rd(d === "L" ? 3 : 9) : rd(Infinity);
            set("sec_fraction", (sn * nn) / Math.pow(10, si - osi));
            break;
          }
          case "M": {
            var nm = rd(2);
            if (!(nm >= 0 && nm <= 59)) throw jsd_sp_fail;
            set("min", nm);
            break;
          }
          case "m": {
            var no = rd(2);
            if (!(no >= 1 && no <= 12)) throw jsd_sp_fail;
            set("mon", no);
            break;
          }
          case "n": case "t":
            recur(" ");
            break;
          case "P": case "p": {
            if (s.length - si < 2) throw jsd_sp_fail;
            var pc = s.charAt(si);
            var ph = (pc === "P" || pc === "p") ? 12 : 0;
            if (!ph && !(pc === "A" || pc === "a")) throw jsd_sp_fail;
            pc = s.charAt(si + 1);
            if (pc === ".") {
              if (s.length - si < 4 || s.charAt(si + 3) !== ".") throw jsd_sp_fail;
              si += 2; pc = s.charAt(si);
            }
            if (!(pc === "M" || pc === "m")) throw jsd_sp_fail;
            si += 2; scanTo = si;
            set("_merid", ph);
            break;
          }
          case "Q": {
            var qs = optSign();
            set("seconds", (qs * rd(Infinity)) / 1000);
            break;
          }
          case "R":
            recur("%H:%M");
            break;
          case "r":
            recur("%I:%M:%S %p");
            break;
          case "S": {
            var ns = rd(2);
            if (!(ns >= 0 && ns <= 60)) throw jsd_sp_fail;
            set("sec", ns);
            break;
          }
          case "s":
            set("seconds", optSign() * rd(Infinity));
            break;
          case "T": case "X":
            recur("%H:%M:%S");
            break;
          case "U": case "W": {
            var nw = rd(2);
            if (!(nw >= 0 && nw <= 53)) throw jsd_sp_fail;
            set(d === "U" ? "wnum0" : "wnum1", nw);
            break;
          }
          case "u": {
            var nu = rd(1);
            if (!(nu >= 1 && nu <= 7)) throw jsd_sp_fail;
            set("cwday", nu);
            break;
          }
          case "V": {
            var nv = rd(2);
            if (!(nv >= 1 && nv <= 53)) throw jsd_sp_fail;
            set("cweek", nv);
            break;
          }
          case "v":
            recur("%e-%b-%Y");
            break;
          case "w": {
            var now = rd(1);
            if (!(now >= 0 && now <= 6)) throw jsd_sp_fail;
            set("wday", now);
            break;
          }
          case "Y": {
            var ys = optSign();
            set("year", ys * (numPat() ? rd(4) : rd(Infinity)));
            break;
          }
          case "y": {
            var ny = rd(2);
            if (!(ny >= 0 && ny <= 99)) throw jsd_sp_fail;
            set("year", ny);
            if (absent("_cent")) set("_cent", ny >= 69 ? 19 : 20);
            break;
          }
          case "Z": case "z": {
            var rest = s.slice(si);
            var zm = rest.match(/^(?:gmt|utc?)?[-+]\d+(?:[,.:]\d+(?::\d+)?)?/i);
            if (!zm) zm = rest.match(/^[A-Za-z.][A-Za-z.\s]*(?:standard|daylight)\s+time\b|^[A-Za-z]+(?:\s+dst)?\b/);
            if (!zm) throw jsd_sp_fail;
            si += zm[0].length; scanTo = si;
            set("zone", zm[0]);
            set("offset", jsd_zone_to_diff(zm[0]));
            break;
          }
          case "%":
            if (s.charAt(si) !== "%") throw jsd_sp_fail;
            si++; scanTo = si;
            break;
          case "+":
            recur("%a %b %e %H:%M:%S %Z %Y");
            break;
          default:
            // (an unknown directive answers the literal "%x")
            if (s.charAt(si) !== "%") throw jsd_sp_fail;
            si++;
            if (fi < fl) {
              if (si >= s.length || s.charAt(si) !== f.charAt(fi)) throw jsd_sp_fail;
              si++; scanTo = si;
            }
            break;
          }
          fi++;
          scanTo = si;
        }
        return si;
      }
      try {
        scan(str, 0, fmt);
      } catch (e) {
        if (e === jsd_sp_fail) return null;
        throw e;
      }
      if (str.length > scanTo) set("leftover", str.slice(scanTo));
      var cent = h._cent; delete h._cent;
      if (cent !== undefined) {
        if (h.cwyear !== undefined) h.cwyear += cent * 100;
        if (h.year !== undefined) h.year += cent * 100;
      }
      var merid = h._merid; delete h._merid;
      if (merid !== undefined && h.hour !== undefined) h.hour = jsd_mod(h.hour, 12) + merid;
      return h;
    }
    Opal.dateJd = {
      toSg: jsd_to_sg, num: jsd_num, int: jsd_int, comp69: jsd_comp69, comp50: jsd_comp50,
      civilToJd: jsd_civil_to_jd, jdToCivil: jsd_jd_to_civil,
      validCivil: jsd_valid_civil, validCommercial: jsd_valid_commercial,
      validOrdinal: jsd_valid_ordinal, ordinalToJd: jsd_ordinal_to_jd,
      commercialToJd: jsd_commercial_to_jd, jdToCommercial: jsd_jd_to_commercial,
      jdToOrdinal: jsd_jd_to_ordinal, validStart: jsd_valid_start,
      dateFromJd: jsd_date_from_jd, dateFromCivil: jsd_date_from_civil,
      fragsToJd: jsd_frags_to_jd, zoneToDiff: jsd_zone_to_diff,
      weeknumToJd: jsd_weeknum_to_jd, validWeeknum: jsd_valid_weeknum,
      strptime: jsd_strptime
    };
  }

  class << self
    def wrap(native)
      instance = allocate
      `#{instance}.start = #{ITALY}`
      `#{instance}.date = #{native}`
      instance
    end

    # Date._strptime(string, format = '%F') -> Hash of the fragments the
    # directive scanner read (nil when the string does not match)
    def _strptime(string, format = '%F')
      string = Opal.coerce_to(string, ::String, :to_str)
      format = Opal.coerce_to(format, ::String, :to_str)
      frags = `Opal.dateJd.strptime(#{string}, #{format})`
      return nil if `frags === null`
      hash = {}
      `Object.keys(frags)`.each do |key|
        hash[key] = `frags[#{key}] === null ? nil : frags[#{key}]`
      end
      hash
    end

    # Date.strptime(string = '-4712-01-01', format = '%F', start = Date::ITALY)
    # (the scan plus d_new_by_frags' completion: a partial string answers
    # today's missing parts, as Date.parse's does)
    def strptime(string = '-4712-01-01', format = '%F', start = ITALY)
      sg = _checked_start(start)
      frags = _strptime(string, format)
      jd = frags.nil? ? nil : _frag_to_jd(frags, sg)
      raise Error, 'invalid date' if jd.nil?
      _from_jd(jd, sg)
    end

    def parse(string, comp = true)
      # (CRuby coerces with to_str before anything else: a non-String-like
      # object, nil included, is a TypeError)
      string = Opal.coerce_to(string, ::String, :to_str)
      frags = _parse(string, comp)
      jd = frags.empty? ? nil : _frag_to_jd(frags, ITALY)
      if jd.nil?
        frags = _parse_rules(string, comp)
        jd = frags.nil? ? nil : _frag_to_jd(frags, ITALY)
      end
      raise Error, 'invalid date' if jd.nil?
      _from_jd(jd, ITALY)
    end

    # @private Date._parse's ISO week rule (the parse_iso21 pattern of
    # date_parse.c). The rest of the CRuby parse engine is not ported: the
    # rule table below answers the other shapes, so only this rule feeds
    # the fragment pipeline.
    def _parse(string, comp = true)
      string = Opal.coerce_to(string, ::String, :to_str)
      frags = {}
      if (m = string.match(/\b(\d{2}|\d{4})?-?w(\d{2})(?:-?(\d))?\b/i))
        if m[1]
          # (the iso21 callback compacts a two-digit year around 1969/2000)
          y = m[1].to_i
          y = `Opal.dateJd.comp69(#{y})` if m[1].length < 4
          frags['cwyear'] = y
        end
        frags['cweek'] = m[2].to_i
        frags['cwday'] = m[3].to_i if m[3]
      end
      frags
    end

    # @private the legacy rule table: the compact numeric forms, the month
    # and day name forms and the separator forms (CRuby reaches these
    # through its full parse engine; the shared :date_parse family pins them)
    def _parse_rules(string, comp = true)
      %x{
        var current_date = new Date();

        var current_day = current_date.getDate(),
            current_month = current_date.getMonth(),
            current_year = current_date.getFullYear(),
            current_wday = current_date.getDay(),
            full_month_name_regexp = #{MONTHNAMES.compact.join('|')};

        function match1(match) { return match[1]; }
        function match2(match) { return match[2]; }
        function match3(match) { return match[3]; }
        function match4(match) { return match[4]; }

        // Converts passed short year (0..99)
        // to a 4-digits year in the range (1969..2068)
        function fromShortYear(fn) {
          return function(match) {
            var short_year = fn(match);

            if (short_year >= 69) {
              short_year += 1900;
            } else {
              short_year += 2000;
            }
            return short_year;
          }
        }

        // Converts month abbr (nov) to a month number
        function fromMonthAbbr(fn) {
          return function(match) {
            var abbr = fn(match).toLowerCase();
            return #{ABBR_MONTHNAMES.index(`abbr`)} + 1;
          }
        }

        function toInt(fn) {
          return function(match) {
            var value = fn(match);
            return parseInt(value, 10);
          }
        }

        // Depending on the 'comp' value appends 20xx to a passed year
        function to2000(fn) {
          return function(match) {
            var value = fn(match);
            if (comp) {
              return value + 2000;
            } else {
              return value;
            }
          }
        }

        // A bare week day name answers the nearest one to today: CRuby's
        // wday fragment group (today's jd minus its weekday, plus the
        // named one) - a day number would roll over at the month edge
        function fromDayName(fn) {
          return function(match) {
            var dayname = fn(match),
                wday = #{DAYNAMES.map(&:downcase).index(`dayname`.downcase)};

            return Opal.dateJd.civilToJd(current_year, current_month + 1, current_day, 2299161) - current_wday + wday;
          }
        }

        // Converts passed month name to a month number
        function fromFullMonthName(fn) {
          return function(match) {
            var month_name = fn(match);
            return #{MONTHNAMES.compact.map(&:downcase).index(`month_name`.downcase)} + 1;
          }
        }

        var rules = [
          {
            // DD as month day number
            regexp: /^(\d{2})$/,
            year: current_year,
            month: current_month + 1,
            day: toInt(match1)
          },
          {
            // DDD as year day number
            regexp: /^(\d{3})$/,
            year: current_year,
            yday: toInt(match1)
          },
          {
            // MMDD as month and day
            regexp: /^(\d{2})(\d{2})$/,
            year: current_year,
            month: toInt(match1),
            day: toInt(match2)
          },
          {
            // YYDDD as year and day number in 1969--2068
            regexp: /^(\d{2})(\d{3})$/,
            year: fromShortYear(toInt(match1)),
            yday: toInt(match2)
          },
          {
            // YYMMDD as year, month and day in 1969--2068
            regexp: /^(\d{2})(\d{2})(\d{2})$/,
            year: fromShortYear(toInt(match1)),
            month: toInt(match2),
            day: toInt(match3)
          },
          {
            // YYYYDDD as year and day number
            regexp: /^(\d{4})(\d{3})$/,
            year: toInt(match1),
            yday: toInt(match2)
          },
          {
            // YYYYMMDD as year, month and day number
            regexp: /^(\d{4})(\d{2})(\d{2})$/,
            year: toInt(match1),
            month: toInt(match2),
            day: toInt(match3)
          },
          {
            // mmm YYYY
            regexp: /^([a-z]{3})[\s\.\/\-](\d{3,4})$/,
            year: toInt(match2),
            month: fromMonthAbbr(match1),
            day: 1
          },
          {
            // DD mmm YYYY
            regexp: /^(\d{1,2})[\s\.\/\-]([a-z]{3})[\s\.\/\-](\d{3,4})$/i,
            year: toInt(match3),
            month: fromMonthAbbr(match2),
            day: toInt(match1)
          },
          {
            // mmm DD YYYY
            regexp: /^([a-z]{3})[\s\.\/\-](\d{1,2})[\s\.\/\-](\d{3,4})$/i,
            year: toInt(match3),
            month: fromMonthAbbr(match1),
            day: toInt(match2)
          },
          {
            // YYYY mmm DD
            regexp: /^(\d{3,4})[\s\.\/\-]([a-z]{3})[\s\.\/\-](\d{1,2})$/i,
            year: toInt(match1),
            month: fromMonthAbbr(match2),
            day: toInt(match3)
          },
          {
            // YYYY-MM-DD YYYY/MM/DD YYYY.MM.DD
            regexp: /^(\-?\d{3,4})[\s\.\/\-](\d{1,2})[\s\.\/\-](\d{1,2})$/,
            year: toInt(match1),
            month: toInt(match2),
            day: toInt(match3)
          },
          {
            // YY-MM-DD
            regexp: /^(\d{2})[\s\.\/\-](\d{1,2})[\s\.\/\-](\d{1,2})$/,
            year: to2000(toInt(match1)),
            month: toInt(match2),
            day: toInt(match3)
          },
          {
            // DD-MM-YYYY
            regexp: /^(\d{1,2})[\s\.\/\-](\d{1,2})[\s\.\/\-](\-?\d{3,4})$/,
            year: toInt(match3),
            month: toInt(match2),
            day: toInt(match1)
          },
          {
            // ddd
            regexp: new RegExp("^(" + #{DAYNAMES.join('|')} + ")$", 'i'),
            jd: fromDayName(match1)
          },
          {
            // mmm (october: this year, first of the month)
            regexp: new RegExp("^(" + full_month_name_regexp + ")$", 'i'),
            year: current_year,
            month: fromFullMonthName(match1),
            day: 1
          },
          {
            // DDth (a bare month day)
            regexp: /^(\d{1,2})(th|nd|rd|st)$/i,
            year: current_year,
            month: current_month + 1,
            day: toInt(match1)
          },
          {
            // monthname daynumber YYYY
            regexp: new RegExp("^(" + full_month_name_regexp + ")[\\s\\.\\/\\-](\\d{1,2})(th|nd|rd)[\\s\\.\\/\\-](\\-?\\d{3,4})$", "i"),
            year: toInt(match4),
            month: fromFullMonthName(match1),
            day: toInt(match2)
          },
          {
            // monthname daynumber
            regexp: new RegExp("^(" + full_month_name_regexp + ")[\\s\\.\\/\\-](\\d{1,2})(th|nd|rd)", "i"),
            year: current_year,
            month: fromFullMonthName(match1),
            day: toInt(match2)
          },
          {
            // daynumber monthname YYYY
            regexp: new RegExp("^(\\d{1,2})(th|nd|rd)[\\s\\.\\/\\-](" + full_month_name_regexp + ")[\\s\\.\\/\\-](\\-?\\d{3,4})$", "i"),
            year: toInt(match4),
            month: fromFullMonthName(match3),
            day: toInt(match1)
          },
          {
            // YYYY monthname daynumber
            regexp: new RegExp("^(\\-?\\d{3,4})[\\s\\.\\/\\-](" + full_month_name_regexp + ")[\\s\\.\\/\\-](\\d{1,2})(th|nd|rd)$", "i"),
            year: toInt(match1),
            month: fromFullMonthName(match2),
            day: toInt(match3)
          }
        ]

        var rule, i, match;

        for (i = 0; i < rules.length; i++) {
          rule = rules[i];
          match = rule.regexp.exec(string);
          if (match) {
            // the fragments are collected as {year, mon, mday} or {year,
            // yday} (the day-name rule answers a jd): the fragment
            // pipeline validates, no JS Date rollover of an invalid part
            var h = {}, frag_names = { month: 'mon', day: 'mday' }, key, v;
            for (key in rule) {
              if (key === 'regexp') continue;
              v = rule[key];
              if (typeof v === 'function') v = v(match);
              if (v == null || isNaN(v)) continue;
              h[frag_names[key] || key] = v;
            }
            return Opal.hash(h);
          }
        }
      }
      raise Error, 'invalid date'
    end

    def today
      wrap `new Date()`
    end

    def gregorian_leap?(year)
      year = Opal.coerce_to(year, ::Integer, :to_int)
      `(year % 4 === 0 && year % 100 !== 0) || (year % 400 === 0)`
    end

    def julian_leap?(year)
      year = Opal.coerce_to(year, ::Integer, :to_int)
      `(year % 4) === 0`
    end

    # Date.new(-4712, 2, -1, ITALY) style: any civil value CRuby's
    # c_valid_civil_p canonicalises (a negative month counts back from the
    # end of the year, a negative day from the last valid day of the month)
    def valid_date?(year, month, mday, start = ITALY)
      `Opal.dateJd.validCivil(#{year}, #{month}, #{mday}, #{start}) !== null`
    end

    alias valid_civil? valid_date?

    def valid_commercial?(cwyear, cweek, cwday, start = ITALY)
      `Opal.dateJd.validCommercial(#{cwyear}, #{cweek}, #{cwday}, #{start}) !== null`
    end

    def valid_ordinal?(year, yday, start = ITALY)
      `Opal.dateJd.validOrdinal(#{year}, #{yday}, #{start}) !== null`
    end

    # (any Numeric answers true - CRuby's valid_jd? only checks the type;
    # a Bignum or Rational included, and the answer must stay a real
    # boolean: an x-string's || chain answers undefined for nil/false)
    def valid_jd?(jd)
      ::Numeric === jd
    end

    def jd(jd = 0, start = ITALY)
      start = _checked_start(start)
      jd = Opal.coerce_to(jd, ::Numeric, :to_f) unless [::Integer, ::Float, ::Rational].any? { |k| k === jd }
      _from_jd(jd, start)
    end

    def commercial(cwyear = -4712, cweek = 1, cwday = 1, start = ITALY)
      start = _checked_start(start)
      v = `Opal.dateJd.validCommercial(#{cwyear}, #{cweek}, #{cwday}, #{start})`
      %x{ if (v === null) { #{::Kernel.raise Error, 'invalid date'} } }
      _from_jd(`v[3]`, start)
    end

    def ordinal(year = -4712, yday = 1, start = ITALY)
      start = _checked_start(start)
      v = `Opal.dateJd.validOrdinal(#{year}, #{yday}, #{start})`
      %x{ if (v === null) { #{::Kernel.raise Error, 'invalid date'} } }
      _from_jd(`v[2]`, start)
    end

    alias civil new

    # val2sg: an invalid start is ignored (CRuby warns), an Infinity start
    # (Date::JULIAN, Date::GREGORIAN) passes
    def _checked_start(start) # @private
      sg = `Opal.dateJd.toSg(#{start})`
      return start if `isFinite(sg) ? Opal.dateJd.validStart(sg) : !isNaN(sg)`
      ITALY
    end

    def _from_jd(jd, start) # @private
      # (a Ruby Rational would poison the JS Double arithmetic below -
      # floor it Ruby-side and carry the day fraction as a Double; CRuby
      # keeps that fraction exact, but the df slot only feeds Double
      # sums, and == compares Rational and Float in float space anyway)
      jd = jd.to_f if jd.is_a?(::Rational)
      instance = allocate
      `
        var v = #{jd}, f = v - Math.floor(v);
        #{instance}.date = Opal.dateJd.dateFromJd(Math.floor(v), #{start});
        #{instance}.start = start;
        if (f) #{instance}.df = f;
      `
      instance
    end

    # @private fragments reach Opal.dateJd as a plain JS object (a Ruby
    # Hash is a JS Map in Opal 2, property reads see nothing); d_new_by_frags'
    # civil fast path first, else the completing chain; nil answers when
    # no fragment builds a date
    def _frag_to_jd(hash, sg) # @private
      return nil if hash.nil? || hash.empty?
      %x{ var frags_obj = {}; }
      hash.each do |k, v|
        `frags_obj[#{k}.$to_s()] = #{v}`
      end
      %x{
        if (frags_obj.jd == null && frags_obj.yday == null &&
            frags_obj.year != null && frags_obj.mon != null && frags_obj.mday != null) {
          var r = Opal.dateJd.validCivil(frags_obj.year, frags_obj.mon, frags_obj.mday, #{sg});
          return r === null ? nil : r[3];
        }
        var jd = Opal.dateJd.fragsToJd(frags_obj, #{sg});
        return jd === null ? nil : jd;
      }
    end

    # @private d_new_by_frags' Date side: the fragments of the parsers
    # below, ITALY start; nothing builds a date is a Date::Error
    def _from_frags(hash, sg) # @private
      jd = _frag_to_jd(hash, sg)
      raise Error, 'invalid date' if jd.nil?
      _from_jd(jd, _checked_start(sg))
    end

    def _iso8601(string)
      string = Opal.coerce_to(string, ::String, :to_str) unless string.nil?
      return {} if string.nil?
      %x{
        // iso8601_ext_datetime and iso8601_bas_datetime of date_parse.c run
        // in that order over one hash; the callback group numbering restarts
        // per pattern (the civil parts carry 9 groups each)
        var h = {};
        var ext_pat = "^\\s*(?:([-+]?\\d{2,}|-)-(\\d{2})?(?:-(\\d{2}))?|([-+]?\\d{2,})?-(\\d{3})|(\\d{4}|\\d{2})?-w(\\d{2})-(\\d)|-w-(\\d))" +
          "(?:t(\\d{2}):(\\d{2})(?::(\\d{2})(?:[,.](\\d+))?)?(z|[-+]\\d{2}(?::?\\d{2})?)?)?\\s*$";
        var bas_pat = "^\\s*(?:([-+]?(?:\\d{4}|\\d{2})|--)(\\d{2}|-)(\\d{2})|([-+]?(?:\\d{4}|\\d{2}))(\\d{3})|-(\\d{3})|(\\d{4}|\\d{2})w(\\d{2})(\\d)|-w(\\d{2})(\\d)|-w-(\\d))" +
          "(?:t?(\\d{2})(\\d{2})(?:(\\d{2})(?:[,.](\\d+))?)?(z|[-+]\\d{2}(?:\\d{2})?)?)?\\s*$";
        var ext = string.match(new RegExp(ext_pat, "i"));
        var bas = string.match(new RegExp(bas_pat, "i"));
        if (ext !== null)
          (function () {
            var s = [], i, y;
            for (i = 0; i <= 14; i++) s[i] = ext[i] === undefined ? null : ext[i];
            function len(i) { return s[i] === null ? 0 : s[i].length; }
            if (s[1] !== null) {
              if (s[3] !== null) h["mday"] = Opal.dateJd.num(s[3]);
              if (s[1] !== "-") {
                y = Opal.dateJd.num(s[1]);
                if (len(1) < 4) y = Opal.dateJd.comp69(y);
                h["year"] = y;
              }
              if (s[2] === null) { if (s[1] !== "-") return; }
              else h["mon"] = Opal.dateJd.num(s[2]);
            }
            else if (s[5] !== null) {
              h["yday"] = Opal.dateJd.num(s[5]);
              if (s[4] !== null) {
                y = Opal.dateJd.num(s[4]);
                if (len(4) < 4) y = Opal.dateJd.comp69(y);
                h["year"] = y;
              }
            }
            else if (s[8] !== null) {
              h["cweek"] = Opal.dateJd.num(s[7]);
              h["cwday"] = Opal.dateJd.num(s[8]);
              if (s[6] !== null) {
                y = Opal.dateJd.num(s[6]);
                if (len(6) < 4) y = Opal.dateJd.comp69(y);
                h["cwyear"] = y;
              }
            }
            else if (s[9] !== null) h["cwday"] = Opal.dateJd.num(s[9]);
            if (s[10] !== null) {
              h["hour"] = Opal.dateJd.num(s[10]);
              h["min"] = Opal.dateJd.num(s[11]);
              if (s[12] !== null) h["sec"] = Opal.dateJd.num(s[12]);
            }
            if (s[13] !== null) h["sec_fraction"] = Number("0." + s[13]);
            if (s[14] !== null) { h["zone"] = s[14]; h["offset"] = Opal.dateJd.zoneToDiff(s[14]); }
          })();
        if (bas !== null)
          (function () {
            var s = [], i, y;
            for (i = 0; i <= 17; i++) s[i] = bas[i] === undefined ? null : bas[i];
            function len(i) { return s[i] === null ? 0 : s[i].length; }
            if (s[3] !== null) {
              h["mday"] = Opal.dateJd.num(s[3]);
              if (s[1] !== "--") {
                y = Opal.dateJd.num(s[1]);
                if (len(1) < 4) y = Opal.dateJd.comp69(y);
                h["year"] = y;
              }
              if (s[2] === "-") { if (s[1] !== "--") return; }
              else h["mon"] = Opal.dateJd.num(s[2]);
            }
            else if (s[5] !== null) {
              h["yday"] = Opal.dateJd.num(s[5]);
              y = Opal.dateJd.num(s[4]);
              if (len(4) < 4) y = Opal.dateJd.comp69(y);
              h["year"] = y;
            }
            else if (s[6] !== null) h["yday"] = Opal.dateJd.num(s[6]);
            else if (s[9] !== null) {
              h["cweek"] = Opal.dateJd.num(s[8]);
              h["cwday"] = Opal.dateJd.num(s[9]);
              y = Opal.dateJd.num(s[7]);
              if (len(7) < 4) y = Opal.dateJd.comp69(y);
              h["cwyear"] = y;
            }
            else if (s[11] !== null) {
              h["cweek"] = Opal.dateJd.num(s[10]);
              h["cwday"] = Opal.dateJd.num(s[11]);
            }
            else if (s[12] !== null) h["cwday"] = Opal.dateJd.num(s[12]);
            if (s[13] !== null) {
              h["hour"] = Opal.dateJd.num(s[13]);
              h["min"] = Opal.dateJd.num(s[14]);
              if (s[15] !== null) h["sec"] = Opal.dateJd.num(s[15]);
            }
            if (s[16] !== null) h["sec_fraction"] = Number("0." + s[16]);
            if (s[17] !== null) { h["zone"] = s[17]; h["offset"] = Opal.dateJd.zoneToDiff(s[17]); }
          })();
        return Opal.hash(h);
      }
    end

    def iso8601(string)
      _from_frags(_iso8601(string), ITALY)
    end

    def _rfc3339(string)
      string = Opal.coerce_to(string, ::String, :to_str) unless string.nil?
      return {} if string.nil?
      %x{
        var m = string.match(/^\s*(-?\d{4})-(\d{2})-(\d{2})(?:[Tt]|\s)(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(z|[-+]\d{2}:\d{2})\s*$/i);
        if (m === null) return Opal.hash({});
        var h = {
          "year": Number(m[1]), "mon": Number(m[2]), "mday": Number(m[3]),
          "hour": Number(m[4]), "min": Number(m[5]), "sec": Number(m[6]),
          "zone": m[8],
        };
        if (m[7] != null) h["sec_fraction"] = Number("0." + m[7]);
        return Opal.hash(h);
      }
    end

    def rfc3339(string)
      _from_frags(_rfc3339(string), ITALY)
    end

    def _rfc2822(string)
      string = Opal.coerce_to(string, ::String, :to_str) unless string.nil?
      return {} if string.nil?
      %x{
        var days = "sun|mon|tue|wed|thu|fri|sat";
        var months = "jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec";
        var pat = new RegExp("^\\s*(?:(" + days + ")\\s*,\\s+)?(\\d{1,2})\\s+(" + months + ")\\s+(-?\\d{2,})\\s+(\\d{2}):(\\d{2})(?::(\\d{2}))?\\s*([-+]\\d{4}|ut|gmt|e[sd]t|c[sd]t|m[sd]t|p[sd]t|[a-ik-z])\\s*$", "i");
        var m = string.match(pat);
        if (m === null) return Opal.hash({});
        var h = {};
        if (m[1] != null) h["wday"] = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].indexOf(m[1].toLowerCase());
        h["mday"] = Number(m[2]);
        h["mon"] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].indexOf(m[3].toLowerCase()) + 1;
        var y = Number(m[4]);
        if (m[4].length < 4) y = Opal.dateJd.comp50(y);
        h["year"] = y;
        h["hour"] = Number(m[5]);
        h["min"] = Number(m[6]);
        if (m[7] != null) h["sec"] = Number(m[7]);
        h["zone"] = m[8];
        // (CRuby's rfc2822 grammar also answers the zone's offset in the
        // fragments: numeric zones directly, the named ones through the
        // RFC table)
        var zn = m[8].toUpperCase();
        if (/^[-+]\d\d\d\d$/.test(zn)) {
          h["offset"] = (zn[0] === "-" ? -1 : 1) * (parseInt(zn.slice(1, 3), 10) * 3600 + parseInt(zn.slice(3), 10) * 60);
        } else {
          var zn_off = { "UT": 0, "UTC": 0, "GMT": 0, "EST": -5, "EDT": -4, "CST": -6,
                         "CDT": -5, "MST": -7, "MDT": -6, "PST": -8, "PDT": -7 }[zn];
          if (zn_off !== undefined) h["offset"] = zn_off * 3600;
        }
        return Opal.hash(h);
      }
    end

    def rfc2822(string)
      _from_frags(_rfc2822(string), ITALY)
    end

    alias rfc822 rfc2822
  end

  def initialize(year = -4712, month = 1, day = 1, start = ITALY)
    start = self.class._checked_start(start)
    v = `Opal.dateJd.validCivil(#{year}, #{month}, #{day}, #{start})`
    %x{ if (v === null) { #{::Kernel.raise Error, 'invalid date'} } }
    @date = `Opal.dateJd.dateFromCivil(v[0], v[1], v[2])`
    @start = start
  end

  attr_reader :start

  def <=>(other)
    %x{
      if (other.$$is_number) {
        return #{jd <=> other}
      }

      if (#{::Date === other}) {
        var a = #{@date}, b = #{other}.date;
        if (!Opal.is_a(#{self}, #{::DateTime})) a.setHours(0, 0, 0, 0);
        if (!Opal.is_a(#{other}, #{::DateTime})) b.setHours(0, 0, 0, 0);
        // (the day fraction a fractional Date.jd argument stored in df
        // rides into the comparison - CRuby compares dates by ajd)
        if (self.df) a = +a + self.df * 86400e3;
        if (other.df) b = +b + other.df * 86400e3;

        if (a < b) {
          return -1;
        }
        else if (a > b) {
          return 1;
        }
        else {
          return 0;
        }
      } else {
        return nil;
      }
    }
  end

  def >>(n)
    `if (!n.$$is_number) #{raise ::TypeError}`

    self << -n
  end

  def <<(n)
    `if (!n.$$is_number) #{raise ::TypeError}`

    prev_month(n)
  end

  def clone
    date = self.class.wrap(@date.dup)
    `date.start = #{@start}`
    `date.df = self.df`
    date
  end

  def_delegators :@date, :sunday?, :monday?, :tuesday?, :wednesday?, :thursday?, :friday?, :saturday?,
    :day, :month, :year, :wday, :yday

  alias mday day
  alias mon month

  # (CRuby answers exactly these five keys; unknown names are ignored and
  # anything but an Array or nil is a TypeError)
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

    all = { year: year, month: month, day: day, yday: yday, wday: wday }
    return all if keys.nil?

    all.select { |k, _v| keys.include?(k) }
  end

  # the JD core's answer for this date (its own reform start decides the
  # calendar day; CRuby's d2sj answers the day NUMBER - a day fraction a
  # fractional Date.jd argument left behind rides the ajd, not the jd)
  def jd
    _jd.floor
  end

  # @private the day number plus that day fraction (0 for a whole date)
  def _jd # @private
    %x{
      var f = self.df;
      var j = Opal.dateJd.civilToJd(#{year}, #{month}, #{day}, Opal.dateJd.toSg(self.start));
      return f ? j + f : j;
    }
  end

  def ajd
    _jd - Rational(1, 2)
  end

  # @private the ajd split for the _ajd_diff seam: whole day plus the seconds
  # inside that day (Date's day starts at its noon - jd*86400 - 43200 - and a
  # Date.jd day fraction rides in the seconds; DateTime overrides all three
  # with its clock, offset and microseconds). The difference is built from
  # these parts because the whole ajd seconds of real jd numbers sum past
  # 2**53, where corelib's Rational arithmetic answers a double-rationalized
  # mess (it goes through a JS Number)
  def _ajd_day # @private
    jd
  end

  def _ajd_secs_of_day # @private
    (_jd - jd) * 86_400 - 43_200
  end

  def _ajd_usecs # @private
    0
  end

  # @private CRuby's Rational day difference between a Date and a DateTime
  # (kept a Rational even when whole - CRuby's f_sub answers (2/1))
  def _ajd_diff(other) # @private
    days = _ajd_day - other._ajd_day
    secs = _ajd_secs_of_day - other._ajd_secs_of_day
    us = _ajd_usecs - other._ajd_usecs
    return (days * 86_400 + secs).to_r / 86_400 if us.zero?
    days + Rational(secs * 1_000_000 + us, 86_400_000_000)
  end

  def amjd
    ajd - Rational(4_800_001, 2)
  end

  def mjd
    jd - 2_400_001
  end

  def ld
    jd - 2_299_160
  end

  def day_fraction
    `self.df || 0`
  end

  def julian?
    `#{jd} < Opal.dateJd.toSg(#{@start})`
  end

  def gregorian?
    !julian?
  end

  def hash
    jd.hash
  end

  # keeps the instant's Julian day and re-reads the civil date under the
  # new reform start (val2sg defaults an invalid start to ITALY, as usual)
  def new_start(start = ITALY)
    start = self.class._checked_start(start)
    new_date = clone
    `new_date.start = start; new_date.date = Opal.dateJd.dateFromJd(Math.floor(#{jd}), start)`
    new_date
  end

  def italy
    new_start(ITALY)
  end

  def england
    new_start(ENGLAND)
  end

  def julian
    new_start(JULIAN)
  end

  def gregorian
    new_start(GREGORIAN)
  end

  def next
    self + 1
  end

  def -(date)
    if date.is_a?(::Date) && !date.is_a?(::DateTime) && !is_a?(::DateTime)
      # (two plain Dates answer the difference of their Julian day numbers
      # - CRuby's ajd comparison, the day fraction of a fractional
      # Date.jd included; the plain Date arithmetic below misreads the
      # reform window)
      return _jd - date._jd
    end
    # any Date/DateTime mix answers CRuby's Rational day difference
    return _ajd_diff(date) if date.is_a?(::Date)
    prev_day(date)
  end

  def +(date)
    next_day(date)
  end

  def prev_day(n = 1)
    %x{
      if (!n.$$is_number) #{raise ::TypeError};
      var c = Opal.dateJd.jdToCivil(Math.floor(#{jd}) - n, Opal.dateJd.toSg(self.start));
      var result = #{clone};
      result.date = Opal.dateJd.dateFromCivil(c[0], c[1], c[2]);
      return result;
    }
  end

  def next_day(n = 1)
    `if (!n.$$is_number) #{raise ::TypeError}`
    prev_day(-n)
  end

  # CRuby's d_lite_lshift: the target year/month come from floor-dividing
  # `year*12 + month-1 - n` by 12, and the day walks back one at a time
  # while it doesn't exist at the target (a short month or the reform
  # gap; the walk answers e.g. 1581-10-09 >> 12 == 1582-10-04)
  def prev_month(n = 1)
    %x{
      if (!n.$$is_number) #{raise ::TypeError}
      var t = #{year} * 12 + (#{month} - 1) - #{n};
      var y = Math.floor(t / 12), m = t - y * 12 + 1, d = #{day};
      var sg = Opal.dateJd.toSg(#{@start});
      var v = null;
      while (true) {
        v = Opal.dateJd.validCivil(y, m, d, sg);
        if (v) break;
        if (--d < 1) { #{raise ::Date::Error, 'invalid date'}; break; }
      }
      var result = #{clone};
      result.date = Opal.dateJd.dateFromCivil(v[0], v[1], v[2]);
      return result;
    }
  end

  def next_month(n = 1)
    `if (!n.$$is_number) #{raise ::TypeError}`
    prev_month(-n)
  end

  # (C: next_year/prev_year are #>>/#<< of n * 12, so the reform snapping
  # of the month shift carries over to them)
  def prev_year(years = 1)
    `if (!years.$$is_number) #{raise ::TypeError}`
    self << (years * 12)
  end

  def next_year(years = 1)
    `if (!years.$$is_number) #{raise ::TypeError}`
    self >> (years * 12)
  end

  def strftime(format = nil)
    if is_a?(::DateTime)
      # (CRuby's DateTime default is its to_s spelling; and ext/date has
      # two extras Time's strftime lacks: %Q is the instant in
      # milliseconds, %+ the ANSI C date-time form - %Z is that same
      # offset spelling for Date/DateTime, never a zone name)
      format = '%FT%T%:z' if format.nil?
      %x{
        format = format.replace(/%(%|Z|Q|\+)/g, function (_, c) {
          if (c === '%') return '%%';
          if (c === 'Q') return String(#{@date}.getTime());
          if (c === '+') return '%a %b %e %H:%M:%S ' + #{zone} + ' %Y';
          return #{zone};
        });
      }
      return @date.strftime(format)
    end

    format = '%F' if format.nil?
    # A Date is at midnight UTC (offset 0), as in CRuby: %s is the seconds
    # since the epoch of that, %z +0000 and %Z +00:00; %Q is the same
    # instant in milliseconds and %+ the ANSI C form (whose zone spelling
    # is that +00:00 too).
    %x{
      format = format.replace(/%(%|Z|Q|\+)/g, function (_, c) {
        if (c === '%') return '%%';
        if (c === 'Q') return String(Math.round((#{jd} - 2440588) * 86400000));
        if (c === '+') return '%a %b %e %H:%M:%S +00:00 %Y';
        return '+00:00';
      });
    }
    # (a day fraction rides into the clock: Date.jd(2451545.5)'s strftime
    # reads 12:00:00, as CRuby's does)
    (::Time.utc(year, month, day) + (day_fraction * 86_400)).strftime(format)
  end

  def to_s
    %x{
      var d = #{@date}, year = d.getFullYear(), month = d.getMonth() + 1, day = d.getDate();
      if (month < 10) { month = '0' + month; }
      if (day < 10) { day = '0' + day; }
      return year + '-' + month + '-' + day;
    }
  end

  def to_time
    Time.new(year, month, day)
  end

  def to_date
    self
  end

  def to_datetime
    DateTime.new(year, month, day)
  end

  def to_n
    @date
  end

  def step(limit, step = 1, &block)
    steps_count = (limit - self).to_i

    steps = if steps_count * step < 0
              []
            elsif steps_count < 0
              (0..-steps_count).step(step.abs).map(&:-@).reverse
            else
              (0..steps_count).step(step.abs)
            end

    result = steps.map { |i| self + i }


    if block_given?
      result.each { |i| yield(i) }
      self
    else
      result
    end
  end

  def upto(max, &block)
    step(max, 1, &block)
  end

  def downto(min, &block)
    step(min, -1, &block)
  end

  def cwyear
    `Opal.dateJd.jdToCommercial(Math.floor(#{jd}), Opal.dateJd.toSg(self.start))[0]`
  end

  def cweek
    `Opal.dateJd.jdToCommercial(Math.floor(#{jd}), Opal.dateJd.toSg(self.start))[1]`
  end

  def cwday
    `Opal.dateJd.jdToCommercial(Math.floor(#{jd}), Opal.dateJd.toSg(self.start))[2]`
  end

  def self._days_in_month(year, month)
    %x{
      var leap = ((year % 4 === 0 && year % 100 !== 0) || year % 400 === 0);
      return [31, (leap ? 29 : 28), 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month];
    }
  end

  alias eql? ==
  alias succ next
end

require 'date/date_time'
require 'date/formatters'
