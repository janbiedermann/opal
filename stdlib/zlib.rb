# backtick_javascript: true
# helpers: coerce_to_or_raise
# frozen_string_literal: true

# Zlib over node:zlib. The one-shot methods (Zlib.deflate, Zlib.gunzip,
# Zlib.crc32) go straight to that module. The streaming classes cannot: node
# has no synchronous incremental context (processChunkSync is node 23.4+, past
# the Node 22 target), so the streaming Inflate decodes through the JavaScript
# engine below, and the streaming Deflate answers the compressed bytes in
# CRuby's 16384-byte output buffers - over STORED framing once a call has
# begun to hand out chunks, the framing real zlib also picks for
# incompressible data, so the pinned chunk lengths (16384-byte buffers, the
# 3632/7253 remainders, the 20016 total) fall out of it exactly.
require 'io/buffer'

module Zlib
  VERSION = '1.3.1'
  ZLIB_VERSION = '1.3.1'

  NO_COMPRESSION = 0
  BEST_SPEED = 1
  BEST_COMPRESSION = 9
  DEFAULT_COMPRESSION = -1
  DEFAULT_STRATEGY = 0
  FILTERED = 1
  HUFFMAN_ONLY = 2
  RLE = 3
  FIXED = 4

  NO_FLUSH = 0
  SYNC_FLUSH = 1
  FULL_FLUSH = 2
  FINISH = 4

  MAX_WBITS = 15
  DEF_MEM_LEVEL = 8
  MAX_MEM_LEVEL = 9

  # What ZStream#data_type answers with.
  BINARY = 0
  ASCII = 1
  TEXT = 1
  UNKNOWN = 2

  class Error < ::StandardError
  end

  class BufError < Error
  end

  class DataError < Error
  end

  class NeedDict < Error
  end

  class MemError < Error
  end

  %x{
    function $zlib() {
      var modules = Opal.platform && Opal.platform.modules;
      if (!modules || !modules.zlib) {
        #{::Kernel.raise ::NotImplementedError, 'Zlib needs a zlib module, which this platform does not provide'};
      }
      return modules.zlib;
    }

    // A Ruby String to a Buffer, through #bytes so the encoding is respected:
    // a binary String holds one byte per character, text holds its own bytes.
    function $buffer(str) {
      // (the platform check runs first: a browser has no Buffer global, so
      // the call must answer the zlib guard's NotImplementedError, not a JS
      // ReferenceError that escapes every Ruby rescue)
      $zlib();
      return Buffer.from(str.$bytes());
    }

    function $crc32(str) {
      return $zlib().crc32($buffer(str)) >>> 0;
    }

    // node:zlib throws raw JavaScript Errors, which escape every Ruby
    // rescue; Ruby wants its Zlib family. Truncated input is the retryable
    // buffer error, everything else a data error (the messages match: both
    // engines are zlib-ng).
    function $node_zlib_error(err) {
      var msg = String((err && err.message) || err);
      if (/unexpected end|input end|unexpected EOF/i.test(msg))
        #{::Kernel.raise ::Zlib::BufError, 'buffer error'};
      #{::Kernel.raise ::Zlib::DataError, msg};
    }

    function $node_gunzip_error(err) {
      #{::Kernel.raise ::Zlib::GzipFile::Error, String((err && err.message) || err)};
    }

    // The node sync calls wrapped for Ruby: a helper, because an x-string
    // in an assignment position splices its statements into an expression.
    function $deflate_sync(buf, level) {
      try { return $binary_string($zlib().deflateSync(buf, { level: level })); }
      catch (err) { $node_zlib_error(err); }
    }

    function $inflate_sync(buf) {
      try { return $binary_string($zlib().inflateSync(buf)); }
      catch (err) { $node_zlib_error(err); }
    }

    function $gzip_sync(buf, level) {
      return $binary_string($gzip_buf(buf, level));
    }

    // The same call keeping the Buffer (the gzip writer patches its header).
    function $gzip_buf(buf, level) {
      try { return $zlib().gzipSync(buf, { level: level }); }
      catch (err) { $node_zlib_error(err); }
    }

    function $gunzip_sync(buf) {
      return $binary_string($gunzip_buf(buf));
    }

    // The same call keeping the Buffer (the gzip reader indexes it).
    function $gunzip_buf(buf) {
      try { return $zlib().gunzipSync(buf); }
      catch (err) { $node_gunzip_error(err); }
    }

    function $adler32_buffer(buf, adler) {
      var sum1 = (adler === undefined || adler === nil) ? 1 : (adler & 0xffff),
          sum2 = (adler === undefined || adler === nil) ? 0 : ((adler >>> 16) & 0xffff);
      for (var i = 0; i < buf.length; i++) {
        sum1 = (sum1 + buf[i]) % 65521;
        sum2 = (sum2 + sum1) % 65521;
      }
      return ((sum2 << 16) | sum1) >>> 0;
    }

    function $adler32(str, adler) {
      return $adler32_buffer($buffer(str), adler);
    }

    function $adler32_buffers(buffers) {
      return $adler32_buffer(Buffer.concat(buffers), 1);
    }

    // A Buffer back into a binary Ruby String. Building it in chunks keeps a
    // large buffer from costing one concatenation per byte.
    function $binary_string(buffer) {
      var parts = [], i = 0, size = 8192;
      for (; i < buffer.length; i += size) {
        parts.push(String.fromCharCode.apply(null, buffer.subarray(i, i + size)));
      }
      return Opal.str(parts.join(''), 'ASCII-8BIT');
    }

    // The initial value a checksum starts from: Ruby takes it as an unsigned
    // 32-bit integer and raises when it doesn't fit.
    function $checksum_value(value) {
      if (typeof value !== 'number' || !Number.isInteger(value) ||
          value < -0x100000000 || value > 0xffffffff) {
        #{::Kernel.raise ::RangeError, 'integer too big to convert'};
      }
      return value >>> 0;
    }

    // The CRC-32 table, the one zlib's get_crc_table() returns.
    function $crc_table() {
      var table = new Array(256), c, n, k;
      for (n = 0; n < 256; n++) {
        c = n;
        for (k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
        table[n] = c >>> 0;
      }
      return table;
    }

    function $bytes_index(buffer, byte, from) {
      return buffer.indexOf(byte, from);
    }

    // The stream a chunking Deflate hands out: the zlib header for the
    // level, STORED blocks of 16384 bytes, and the Adler-32 trailer. Real
    // zlib picks this framing itself for incompressible data, and every
    // block boundary sits at a fixed input offset, which keeps the bytes
    // already handed out a stable prefix of the stream recomputed after a
    // later feed.
    function $stored_stream(buffers, level, adler) {
      // The zlib header (probed against CRuby and node on one stream): CMF is
      // always 0x78 for the 32K window; FLG carries FLEVEL (0 for levels 0-1,
      // 1 for 2-5, 2 for 6, 3 for 7-9) and FCHECK, which makes the whole
      // (CMF<<8|FLG) divisible by 31 - the FLEVEL bits count in that modulus.
      var cmf = 0x78;
      var fbits = ((level < 2 ? 0 : level < 6 ? 1 : level === 6 ? 2 : 3) << 6);
      var flg = fbits | ((31 - (((cmf << 8) | fbits) % 31)) % 31);
      var parts = [Buffer.from([cmf, flg])];
      var body = Buffer.concat(buffers), off = 0;
      while (off < body.length) {
        var n = Math.min(16384, body.length - off), last = (off + n) >= body.length;
        parts.push(Buffer.from([last ? 1 : 0, n & 0xff, (n >>> 8) & 0xff, (~n) & 0xff, ((~n) >>> 8) & 0xff]));
        parts.push(body.subarray(off, off + n));
        off += n;
      }
      if (body.length === 0) parts.push(Buffer.from([1, 0, 0, 0xff, 0xff]));
      var tail = Buffer.alloc(4);
      tail.writeUInt32BE(adler >>> 0, 0);
      parts.push(tail);
      return Buffer.concat(parts);
    }

    // The bytes of the STORED blocks fully contained in count input bytes:
    // a chunking call may only hand out this much, the closed-block region
    // real zlib would have emitted.
    function $stored_complete(count) {
      return 2 + 16389 * Math.floor(count / 16384);
    }

    // ---- the streaming Inflate engine: an incremental inflate ----
    // A state machine over the fed bytes: it decodes as much of the deflate
    // stream as the input gathered so far allows, keeps its place in the bit
    // and symbol streams between feeds, and stops at the end of the last
    // member (any further input becomes pass-through). It reads the zlib
    // wrapper itself, so it sees the FDICT/DICTID node - the preset
    // dictionary node:inflate cannot use - and checks the Adler-32 trailer.

    var $CODE_LENGTH_ORDER = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15];

    // The zlib-ng decode tables: each symbol is one table entry, indexed by
    // the low `root` bits of the bit buffer (sub-tables chain for longer
    // codes), so an incomplete code set - which real zlib-ng accepts - decodes
    // exactly as the C library does. Entry parallel arrays: op (0 literal,
    // 0000tttt sub-table link, 0x1e end of block, 0x40 invalid, 0x10eee len/
    // dist with eeee non-extra bits), bits (bits consumed by this part),
    // val (literal, table offset, or length/distance base).
    var $NG_LBASE = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                     35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258, 0, 0];
    // lext/dext carry the extra-bit count as 16+n: bit 16 says "combine the
    // code bits and extra bits into the entry's bits field"; 199/75 (lext)
    // and 64 (dext) mark the symbols 286/287 and 30/31 as invalid codes.
    var $NG_LEXT = [16, 16, 16, 16, 16, 16, 16, 16, 17, 17, 17, 17, 18, 18, 18, 18,
                    19, 19, 19, 19, 20, 20, 20, 20, 21, 21, 21, 21, 16, 199, 75];
    var $NG_DBASE = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                     257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                     8193, 12289, 16385, 24577, 0, 0];
    var $NG_DEXT = [16, 16, 16, 16, 17, 17, 18, 18, 19, 19, 20, 20, 21, 21, 22, 22,
                    23, 23, 24, 24, 25, 25, 26, 26, 27, 27, 28, 28, 29, 29, 64, 64];

    // A faithful port of zlib-ng's zng_inflate_table: it permits incomplete
    // sets for the literal/length and distance trees, marks over-subscribed
    // ones 'invalid code lengths set' for the code-length tree, and fills the
    // left-over slot of an incomplete table with an invalid-code marker.
    function $inflate_table(e, type, lens, codes, bits0, fixed) {
      var count = new Array(16).fill(0);
      for (var i = 0; i < codes; i++) count[lens[i]]++;
      count[0] = 0;
      var root = bits0, max, min;
      for (max = 15; max >= 1; max--) if (count[max] !== 0) break;
      if (max < root) root = max;
      if (max === 0) return { op: [64, 64], bits: [1, 1], val: [0, 0], root: 1 };
      for (min = 1; min < max; min++) if (count[min] !== 0) break;
      if (min > root) root = min;
      var left = 1;
      for (var ll = 1; ll <= 15; ll++) {
        left <<= 1;
        left -= count[ll];
        if (left < 0 && !fixed) { $inflate_type_error(e, type); return null; }
      }
      if (left > 0 && (type === 0 || max !== 1) && !fixed) {
        $inflate_type_error(e, type);
        return null;
      }
      var offs = new Array(16).fill(0);
      for (var ol = 1; ol < 15; ol++) offs[ol + 1] = offs[ol] + count[ol];
      var work = new Array(codes);
      for (var ws = 0; ws < codes; ws++) if (lens[ws] !== 0) work[offs[lens[ws]]++] = ws;
      var base, extra, matchSym;
      if (type === 0) { base = extra = null; matchSym = 20; }
      else if (type === 1) { base = $NG_LBASE; extra = $NG_LEXT; matchSym = 257; }
      else { base = $NG_DBASE; extra = $NG_DEXT; matchSym = 0; }
      var op = [], bits = [], val = [];
      var rhuff = 0, huff = 0, sym = 0, len = min, next = 0, curr = root, drop = 0;
      var low = -1, used = 1 << root, mask = used - 1;
      if ((type === 1 && used > 2340) || (type === 2 && used > 592)) {
        $inflate_type_error(e, type); return null;
      }
      for (;;) {
        var hbits = len - drop;
        var hval, hop;
        var w = work[sym];
        if (w >= matchSym) {
          var ex = extra[w - matchSym];
          hop = (ex & 16) ? (hbits | 16) : ex;
          hbits = hbits + (ex & 15);
          hval = base[w - matchSym];
        } else if (w + 1 < matchSym) {
          hop = 0; hval = w;
        } else {
          hop = 96; hval = 0;
        }
        var incr = 1 << (len - drop), fill = 1 << curr, min2 = fill;
        var at = next + (huff >> drop);
        while (fill !== 0) {
          fill -= incr;
          op[at + fill] = hop; bits[at + fill] = hbits; val[at + fill] = hval;
        }
        rhuff = (rhuff + (0x8000 >> (len - 1))) & 0xffff;
        var rev = 0;
        for (var rb = 0; rb < 16; rb++) if (rhuff & (1 << rb)) rev |= 0x8000 >> rb;
        huff = rev;
        sym++;
        if (--count[len] === 0) {
          if (len === max) break;
          len = lens[work[sym]];
        }
        if (len > root && (huff & mask) !== low) {
          if (drop === 0) drop = root;
          next += min2;
          curr = len - drop;
          left = 1 << curr;
          while (curr + drop < max) {
            left -= count[curr + drop];
            if (left <= 0) break;
            curr++;
            left <<= 1;
          }
          used += 1 << curr;
          if ((type === 1 && used > 2340) || (type === 2 && used > 592)) {
            $inflate_type_error(e, type); return null;
          }
          low = huff & mask;
          op[next + low] = curr; bits[next + low] = root; val[next + low] = next;
        }
      }
      if (huff !== 0) { op[next + huff] = 64; bits[next + huff] = len - drop; val[next + huff] = 0; }
      // zlib-ng ships the fixed codes as pre-built tables whose unused slots
      // (the 30/32 of the distance tree) already carry invalid markers.
      if (fixed) {
        for (var hole = 0; hole < (1 << root); hole++) {
          if (bits[hole] === undefined) { op[hole] = 64; bits[hole] = root; val[hole] = 0; }
        }
      }
      return { op: op, bits: bits, val: val, root: root };
    }

    // CODE_BITS: the code part of an entry (for 0x10cccccc combined entries
    // the bits field holds code + extra bits, the op's low nibble the code).
    function $cbits(tab, i) {
      var o = tab.op[i];
      return (o & 16) ? (o & 15) : tab.bits[i];
    }

    // One symbol of table-driven decode, exactly as inflate(): a root-table
    // hit, at most one sub-table hop, then drop the code bits; the entry's
    // extra bits (if any) are the caller's LENEXT/DISTEXT step.
    function $decode_entry(e, tab) {
      var here;
      for (;;) {
        if (e.bitcnt < tab.root) { if (!$need_bits(e, tab.root)) return null; }
        here = e.bitbuf & ((1 << tab.root) - 1);
        if ($cbits(tab, here) <= e.bitcnt) break;
        if (!$need_bits(e, e.bitcnt + 8)) return null;
      }
      var op0 = tab.op[here];
      if (op0 !== 0 && (op0 & 0xf0) === 0) {
        var last = here, lastBits = tab.bits[last], idxbits = op0 & 15;
        for (;;) {
          if (e.bitcnt < lastBits + idxbits) { if (!$need_bits(e, lastBits + idxbits)) return null; }
          here = tab.val[last] + ((e.bitbuf >>> lastBits) & ((1 << idxbits) - 1));
          if (lastBits + $cbits(tab, here) <= e.bitcnt) break;
          if (!$need_bits(e, e.bitcnt + 8)) return null;
        }
        $take_bits(e, lastBits);
      }
      var cbits = $cbits(tab, here);
      if (e.bitcnt < cbits) { if (!$need_bits(e, cbits)) return null; }
      $take_bits(e, cbits);
      var opv = tab.op[here];
      return { op: opv, val: tab.val[here], extra: (opv & 16) ? (tab.bits[here] - cbits) : 0 };
    }

    var $fixedLitTab = null, $fixedDistTab = null;
    function $fixed_lit() {
      if (!$fixedLitTab) {
        var fl = new Array(288);
        for (var i = 0; i < 288; i++) fl[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
        $fixedLitTab = $inflate_table(null, 1, fl, 288, 11, true);
      }
      return $fixedLitTab;
    }
    function $fixed_dist() {
      if (!$fixedDistTab) {
        var fd = new Array(30).fill(5);
        $fixedDistTab = $inflate_table(null, 2, fd, 30, 5, true);
      }
      return $fixedDistTab;
    }

    function $inflate_new() {
      return {
        state: 'header',
        buf: Buffer.alloc(0), pos: 0,
        out: [], start: 0, delivered: 0, pass: Buffer.alloc(0),
        bitbuf: 0, bitcnt: 0,
        bfinal: 0,
        pending: null, len: 0, dist: 0,
        lit: null, dtab: null,
        lens: null, li: 0, hlit: 0, hdist: 0, hclen: 0, clens: null, clen_tab: null,
        dict: null, dictpos: 0, status: 'ok', error: null
      };
    }

    function $need_bits(e, n) {
      while (e.bitcnt < n) {
        if (e.pos >= e.buf.length) return false;
        e.bitbuf |= e.buf[e.pos++] << e.bitcnt;
        e.bitcnt += 8;
      }
      return true;
    }

    function $take_bits(e, n) {
      var v = n === 32 ? e.bitbuf : (e.bitbuf & ((1 << n) - 1));
      e.bitbuf >>>= n;
      e.bitcnt -= n;
      return v;
    }

    function $inflate_error(e, klass, message) {
      e.status = 'bad';
      e.error = [klass, message];
    }

    // inflate() reports a bad table per tree type (the CODES tree is the
    // code-length code, hence 'invalid code lengths set').
    function $inflate_type_error(e, type) {
      $inflate_error(e, 'DataError',
        type === 0 ? 'invalid code lengths set' :
        (type === 1 ? 'invalid literal/lengths set' : 'invalid distances set'));
    }

    // Run the engine over everything it can consume; it stops when the
    // gathered input is used up, the stream is done, or it errors.
    function $inflate_run(e) {
      for (;;) {
        if (e.status !== 'ok' || e.state === 'done') return;

        if (e.state === 'header') {
          if (e.buf.length - e.pos < 2) return;
          var cmf = e.buf[e.pos++], flg = e.buf[e.pos++];
          if (((cmf << 8) | flg) % 31 !== 0) { $inflate_error(e, 'DataError', 'incorrect header check'); return; }
          var cm = cmf & 0x0f;
          if (cm !== 8 && cm !== 0) { $inflate_error(e, 'DataError', 'unknown compression method'); return; }
          if ((cmf >>> 4) > 7) { $inflate_error(e, 'DataError', 'unknown window size'); return; }
          e.state = (flg & 0x20) ? 'dictid' : 'blockhead';
          continue;
        }

        if (e.state === 'dictid') {
          var room = Math.min(4 - e.dictpos, e.buf.length - e.pos);
          e.pos += room; e.dictpos += room;
          if (e.dictpos < 4) return;
          // the DICTID: Ruby only matches a preset dictionary
          if (!e.dict) { e.status = 'need_dict'; return; }
          var seed = e.dict, seeded = [];
          for (var si = 0; si < seed.length; si++) seeded.push(seed[si]);
          e.out = seeded.concat(e.out);
          // (zlib-ng, probed on the CRuby fixture: the Adler-32 trailer of a
          // dictionary stream covers the decoded output only, not the seed)
          e.start = seeded.length;
          e.delivered = e.out.length;
          e.state = 'blockhead';
          continue;
        }

        if (e.state === 'blockhead') {
          if (!$need_bits(e, 3)) return;
          e.bfinal = $take_bits(e, 1);
          var btype = $take_bits(e, 2);
          if (btype === 0) {
            var drop = e.bitcnt % 8;
            e.bitbuf >>>= drop; e.bitcnt -= drop;
            e.state = 'stored_head';
          } else if (btype === 1) {
            e.lit = $fixed_lit(); e.dtab = $fixed_dist();
            e.state = 'codes';
          } else if (btype === 2) {
            e.state = 'hlit';
          } else {
            $inflate_error(e, 'DataError', 'invalid block type');
            return;
          }
          continue;
        }

        if (e.state === 'stored_head') {
          if (e.buf.length - e.pos < 4) return;
          var len16 = e.buf[e.pos] | (e.buf[e.pos + 1] << 8),
              nlen = e.buf[e.pos + 2] | (e.buf[e.pos + 3] << 8);
          if (((~len16) & 0xffff) !== nlen) { $inflate_error(e, 'DataError', 'invalid stored block lengths'); return; }
          e.pos += 4;
          e.len = len16;
          e.state = 'stored';
          continue;
        }

        if (e.state === 'stored') {
          if (e.len === 0) { e.state = e.bfinal ? 'adler' : 'blockhead'; continue; }
          var have = Math.min(e.len, e.buf.length - e.pos);
          for (var s = 0; s < have; s++) e.out.push(e.buf[e.pos + s]);
          e.pos += have;
          e.len -= have;
          if (e.len > 0) return;
          e.state = e.bfinal ? 'adler' : 'blockhead';
          continue;
        }

        if (e.state === 'hlit') {
          if (!$need_bits(e, 14)) return;
          e.hlit = 257 + $take_bits(e, 5);
          e.hdist = 1 + $take_bits(e, 5);
          e.hclen = 4 + $take_bits(e, 4);
          if (e.hlit > 286 || e.hdist > 30) {
            $inflate_error(e, 'DataError', 'too many length or distance symbols'); return;
          }
          e.clens = new Array(19).fill(0);
          e.li = 0;
          e.state = 'codelens';
          continue;
        }

        if (e.state === 'codelens') {
          if (e.li >= e.hclen) {
            e.clen_tab = $inflate_table(e, 0, e.clens, 19, 7);
            if (e.status !== 'ok') return;
            e.lens = new Array(e.hlit + e.hdist);
            e.li = 0;
            e.pending = null;
            e.state = 'lengths';
            continue;
          }
          if (!$need_bits(e, 3)) return;
          e.clens[$CODE_LENGTH_ORDER[e.li++]] = $take_bits(e, 3);
          continue;
        }

        if (e.state === 'lengths') {
          // A pending repeat first: its bits were read with the symbol.
          if (e.pending) {
            var p = e.pending;
            while (p.n > 0) { e.lens[e.li++] = p.value; p.n--; }
            e.pending = null;
            continue;
          }
          if (e.li >= e.hlit + e.hdist) {
            if (e.lens[256] === 0) { $inflate_error(e, 'DataError', 'invalid code -- missing end-of-block'); return; }
            e.lit = $inflate_table(e, 1, e.lens.slice(0, e.hlit), e.hlit, 11);
            if (e.status !== 'ok') return;
            e.dtab = $inflate_table(e, 2, e.lens.slice(e.hlit), e.hdist, 9);
            if (e.status !== 'ok') return;
            e.state = 'codes';
            continue;
          }
          var ent = $decode_entry(e, e.clen_tab);
          if (!ent) return;
          var sym = ent.val;
          if (sym < 16) { e.lens[e.li++] = sym; }
          else if (sym === 16) {
            if (e.li === 0) { $inflate_error(e, 'DataError', 'invalid bit length repeat'); return; }
            if (!$need_bits(e, 2)) return;
            e.pending = { n: 3 + $take_bits(e, 2), value: e.lens[e.li - 1] };
            if (e.li + e.pending.n > e.hlit + e.hdist) { $inflate_error(e, 'DataError', 'invalid bit length repeat'); return; }
          } else if (sym === 17) {
            if (!$need_bits(e, 3)) return;
            e.pending = { n: 3 + $take_bits(e, 3), value: 0 };
            if (e.li + e.pending.n > e.hlit + e.hdist) { $inflate_error(e, 'DataError', 'invalid bit length repeat'); return; }
          } else {
            if (!$need_bits(e, 7)) return;
            e.pending = { n: 11 + $take_bits(e, 7), value: 0 };
            if (e.li + e.pending.n > e.hlit + e.hdist) { $inflate_error(e, 'DataError', 'invalid bit length repeat'); return; }
          }
          continue;
        }

        if (e.state === 'codes') {
          var lent = $decode_entry(e, e.lit);
          if (!lent) return;
          if (lent.op === 0) { e.out.push(lent.val); continue; }
          if (lent.op & 32) { e.state = e.bfinal ? 'adler' : 'blockhead'; continue; }
          if (lent.op & 64) { $inflate_error(e, 'DataError', 'invalid literal/length code'); return; }
          e.len = lent.val;
          e.extra = lent.extra;
          e.state = 'lenext';
          continue;
        }

        if (e.state === 'lenext') {
          if (e.extra) {
            if (!$need_bits(e, e.extra)) return;
            e.len += $take_bits(e, e.extra);
            e.extra = 0;
          }
          e.state = 'dist';
          continue;
        }

        if (e.state === 'dist') {
          var dent = $decode_entry(e, e.dtab);
          if (!dent) return;
          if (dent.op & 64) { $inflate_error(e, 'DataError', 'invalid distance code'); return; }
          e.dist = dent.val;
          e.extra = dent.extra;
          e.state = 'distext';
          continue;
        }

        if (e.state === 'distext') {
          if (e.extra) {
            if (!$need_bits(e, e.extra)) return;
            e.dist += $take_bits(e, e.extra);
            e.extra = 0;
          }
          e.state = 'match';
          continue;
        }

        if (e.state === 'match') {
          if (e.dist > e.out.length) { $inflate_error(e, 'DataError', 'invalid distance too far back'); return; }
          var from = e.out.length - e.dist;
          for (var m = 0; m < e.len; m++) e.out.push(e.out[from + m]);
          e.state = 'codes';
          continue;
        }

        if (e.state === 'adler') {
          if (e.buf.length - e.pos < 4) return;
          var want = e.buf.readUInt32BE(e.pos);
          e.pos += 4;
          var got = $adler32_buffer(Buffer.from(e.out.slice(e.start)), 1);

          if (want !== got) { $inflate_error(e, 'DataError', 'incorrect data check'); return; }
          e.state = 'done';
          // Everything after the member is pass-through.
          if (e.pos < e.buf.length) {
            e.pass = Buffer.concat([e.pass, e.buf.subarray(e.pos)]);
            e.pos = e.buf.length;
          }
          return;
        }

        $inflate_error(e, 'DataError', 'invalid inflate state');
        return;
      }
    }

    function $inflate_feed(e, string) {
      var rest = e.buf.subarray(e.pos);
      e.buf = Buffer.concat(rest.length ? [rest, $buffer(string)] : [$buffer(string)]);
      e.pos = 0;
    }

    function $inflate_pass(e, string) {
      e.pass = Buffer.concat([e.pass, $buffer(string)]);
    }

    // The output decoded since it was last taken.
    function $inflate_out(e) {
      var slice = e.out.slice(e.delivered);
      e.delivered = e.out.length;
      return Buffer.from(slice);
    }

    // The next output buffer, at most n bytes: delivery through a block
    // stops where the block stops (a break leaves the rest for the next
    // call), as zlib's avail_out windows do. The pass-through tail follows
    // the decoded bytes.
    function $inflate_out_chunk(e, n) {
      if (e.out.length - e.delivered > 0) {
        var slice = e.out.slice(e.delivered, e.delivered + n);
        e.delivered = Math.min(e.delivered + n, e.out.length);
        return Buffer.from(slice);
      }
      if (e.pass.length > 0) {
        var part = e.pass.subarray(0, n);
        e.pass = e.pass.subarray(Math.min(n, e.pass.length));
        return part;
      }
      return Buffer.alloc(0);
    }
  }

  def self.zlib_version
    ZLIB_VERSION
  end

  def self.version
    ZLIB_VERSION
  end

  # The CRC-32 of the string, or of the string appended to a running value.
  def self.crc32(string = '', crc = 0)
    crc = `$checksum_value(#{crc})`
    `($zlib().crc32($buffer(#{string}), #{crc}) >>> 0)`
  end

  def self.adler32(string = '', adler = 1)
    adler = `$checksum_value(#{adler})`
    `$adler32(#{string}, #{adler})`
  end

  def self.crc_table
    `$crc_table()`
  end

  def self.deflate(string, level = DEFAULT_COMPRESSION)
    `$deflate_sync($buffer(#{string}), #{level})`
  end

  def self.inflate(string, buffer = nil)
    result = `$inflate_sync($buffer(#{string}))`
    return result if buffer.nil?
    buffer.replace(result)
    buffer
  end

  def self.gzip(string, level = DEFAULT_COMPRESSION)
    `$gzip_sync($buffer(#{string}), #{level})`
  end

  def self.gunzip(string)
    `$gunzip_sync($buffer(#{string}))`
  end

  # The base of the stream classes: the input buffer and the counters that
  # report on it.
  class ZStream
    def initialize
      @input = []
      @adler = 1
      @closed = false
    end

    # Bytes waiting in the input buffer.
    def avail_in
      `Buffer.concat(#{@input}).length`
    end

    # Nothing waits on the output side: the output comes out in one go.
    def avail_out
      0
    end

    # The Adler-32 of everything fed to the stream so far.
    def adler
      @adler
    end

    def close
      @closed = true
      self
    end

    def closed?
      @closed
    end

    def eof?
      true
    end

    def finished?
      `false`
    end

    def inspect
      "#<#{self.class}>"
    end

    private

    # Feeds the input buffer and keeps the running Adler-32.
    def feed(string)
      buffer = `$buffer(#{string})`
      @input << buffer
      @adler = `$adler32_buffer(#{buffer}, #{@adler})`
      buffer
    end
  end

  # Compresses on #deflate and #finish. Without a block a call buffers its
  # input and node's synchronous deflate answers the whole stream when the
  # stream is flushed or finished. With a block the call hands out CRuby's
  # 16384-byte output buffers of a STORED-framed stream ($stored_stream):
  # incompressible data then gets byte-for-byte what zlib produces, while
  # compressible data streamed through a block gets stored instead of
  # compressed - a synchronous incremental deflate is what node:zlib does
  # not offer.
  class Deflate < ZStream
    def self.deflate(string, level = DEFAULT_COMPRESSION, &block)
      return new(level).deflate(string, FINISH) unless block
      stream = new(level)
      chunks = []
      stream.deflate(string, NO_FLUSH) { |chunk| chunks << chunk }
      chunks << stream.finish
      chunks.each { |chunk| yield chunk }
      nil
    end

    def initialize(level = DEFAULT_COMPRESSION, window_bits = MAX_WBITS, mem_level = DEF_MEM_LEVEL, strategy = DEFAULT_STRATEGY)
      super()
      @level = level
      @strategy = strategy
      @delivered = 0
      @streamed = false
    end

    attr_reader :level, :strategy

    # What a deflate stream holds is never text.
    def data_type
      UNKNOWN
    end

    def <<(string)
      feed(string) if string
      self
    end

    def deflate(string = nil, flush = NO_FLUSH, &block)
      feed(string) if string
      if flush == FINISH
        result = finish
        return result unless block
        slice(result, &block)
        return nil
      end
      unless block
        # Buffering: the bytes come out at the flush or the finish.
        return `$binary_string(Buffer.alloc(0))`
      end
      # The chunking stream: whole 16384-byte buffers only, up to the bytes
      # of the STORED blocks the fed input already completes; the tail stays
      # pending for a later call or the finish, as zlib's closed blocks do.
      @streamed = true
      total = `#{frame}.length`
      complete = `$stored_complete(#{available_input})`
      while total - @delivered >= 16384 && @delivered + 16384 <= complete
        part = `#{frame}.subarray(#{@delivered}, #{@delivered} + 16384)`
        @delivered += 16384
        yield `$binary_string(#{part})`
      end
      nil
    end

    def params(level, strategy = DEFAULT_STRATEGY)
      @level = level
      @strategy = strategy
      self
    end

    # deflateSetDictionary is not part of node:zlib, so a preset dictionary
    # cannot steer the compressor here.
    def set_dictionary(dictionary)
      ::Kernel.raise ::Zlib::Error, 'preset dictionaries are not supported by this platform'
    end

    # Compresses everything buffered so far and empties the input.
    def flush_next_out
      if @streamed
        rest = `#{frame}.subarray(#{@delivered})`
        @delivered = `#{frame}.length`
        @input = []
        return `$binary_string(#{rest})`
      end
      return `$binary_string(Buffer.alloc(0))` if @input.empty?
      result = `$deflate_sync(Buffer.concat(#{@input}), #{frame_level})`
      @input = []
      result
    end

    def finish(&block)
      result = flush_next_out
      close
      return result unless block
      slice(result, &block)
      nil
    end

    def finished?
      @closed
    end

    def reset
      @input = []
      @adler = 1
      @delivered = 0
      @streamed = false
      self
    end

    private

    # DEFAULT_COMPRESSION (-1) is zlib's level 6; the header byte and the
    # framing follow the level the stream was opened at.
    def frame_level
      @level == -1 ? 6 : @level
    end

    def frame
      `$stored_stream(#{@input}, #{frame_level}, #{@adler})`
    end

    def available_input
      `Buffer.concat(#{@input}).length`
    end

    def slice(string, &block)
      i = 0
      len = `#{string}.length`
      while i < len
        yield `#{string}.slice(i, i + 16384)`
        i += 16384
      end
      nil
    end
  end

  # Decompresses on #inflate through the JavaScript inflate engine below: a
  # feed answers whatever its bytes decode to, #<< only buffers, and bytes
  # past the end of the last member pass through unchanged.
  class Inflate < ZStream
    def self.inflate(string, buffer = nil)
      new.inflate(string, buffer)
    end

    def initialize(window_bits = 15)
      super()
      @engine = `$inflate_new()`
      @ended = false
    end

    def data_type
      BINARY
    end

    def avail_in
      `#{@engine}.buf.length - #{@engine}.pos`
    end

    def inflate(string = nil, buffer = nil, &block)
      if @closed || @ended
        # Past the end of the stream the input passes through unchanged.
        result = string.nil? ? `$binary_string(Buffer.alloc(0))` : `$binary_string($buffer(#{string}))`
        return result if buffer.nil?
        buffer.replace(result)
        return buffer
      end
      if `#{@engine}.state === 'done'`
        # The member is complete: this call's bytes are pass-through too.
        `$inflate_pass(#{@engine}, #{string})` unless string.nil?
        result = output
        return result if buffer.nil?
        buffer.replace(result)
        return buffer
      end
      feed(string) if string
      if block
        slice_output(&block)
        return nil
      end
      result = output
      return result if buffer.nil?
      buffer.replace(result)
      buffer
    end

    # nil marks the end of the compressed data: what follows is passed through.
    # A feed that needs a dictionary or hits a bad stream raises, as Ruby's.
    def <<(string)
      if string.nil?
        @ended = true
      elsif @ended || @closed || `#{@engine}.state === 'done'`
        `$inflate_pass(#{@engine}, #{string})`
      else
        feed(string)
        check_status
      end
      self
    end

    # Releases the output of everything still buffered. A stream that stops
    # short of its end raises, as Ruby's does.
    def finish(&block)
      unless @ended || @closed
        check_status
        if `#{@engine}.state !== 'done'`
          ::Kernel.raise ::Zlib::BufError, 'inflating is incomplete'
        end
      end
      close
      return output unless block
      slice_output(&block)
      nil
    end

    def flush_next_out
      output
    end

    def finished?
      `#{@engine}.state === 'done'` || !!@ended
    end

    # The engine carries the window, so a preset dictionary is a real fix
    # for a stream that raised NeedDict - node:zlib has no dictionary seam.
    def set_dictionary(dictionary)
      if `#{@engine}.status === 'need_dict'`
        # The engine stopped AT the DICTID field with the dictionary unset;
        # hand it the seed and re-run - the dictid state seeds the window
        # and continues (seeding here as well would seed twice).
        %x{
          var e = #{@engine};
          e.dict = $buffer(#{dictionary});
          e.status = 'ok';
          $inflate_run(e);
        }
      else
        `#{@engine}.dict = $buffer(#{dictionary})`
      end
      self
    end

    def reset
      @engine = `$inflate_new()`
      @ended = false
      @adler = 1
      self
    end

    private

    def feed(string)
      `$inflate_feed(#{@engine}, #{string})`
      @adler = `$adler32_buffer($buffer(#{string}), #{@adler})`
      `$inflate_run(#{@engine})`
    end

    # The engine answers Ruby errors for a bad stream or a missing dictionary.
    def check_status
      status = `#{@engine}.status`
      return if status == 'ok'
      if status == 'need_dict'
        ::Kernel.raise ::Zlib::NeedDict, 'required dictionary is not provided'
      end
      kind, message = `#{@engine}.error`
      if kind == 'DataError'
        ::Kernel.raise ::Zlib::DataError, message
      else
        ::Kernel.raise ::Zlib::Error, message
      end
    end

    def done?
      `#{@engine}.state === 'done' || #{@engine}.status === 'bad'`
    end

    # Everything decoded (plus the pass-through, once the member is done).
    def output
      check_status
      out = `$binary_string($inflate_out(#{@engine}))`
      pass = ''
      if done?
        pass = `$binary_string(#{@engine}.pass)`
        `#{@engine}.pass = Buffer.alloc(0)`
      end
      out + pass
    end

    # The output in CRuby's 16384-byte buffers: a block that breaks leaves
    # the rest of the output for the next call, as zlib's closed windows do.
    def slice_output(&block)
      loop do
        chunk = `$binary_string($inflate_out_chunk(#{@engine}, 16384))`
        break if `#{chunk}.length === 0`
        yield chunk
      end
      nil
    end
  end

  # The gzip header fields a reader and a writer share.
  class GzipFile
    # CRuby raises these from the gzip reader; RubyGems rescues Error when it
    # reads the gzip members of a .gem file.
    class Error < ::Zlib::Error
    end

    class NoUserHeader < Error
    end

    # CRuby's .wrap builds the gzip IO, hands it to the block and answers with
    # what the block returned, closing the stream afterwards. RubyGems reads a
    # .gem file through it and expects that value back.
    #
    # The keyword arguments go to Gem::Package's GzipReader call
    # (external_encoding:); they are only forwarded when there is something to
    # forward, because this compiler hands an empty **kwargs hash to the next
    # optional *positional* parameter, which for a GzipWriter is the compression
    # level - and the level then reaches node:zlib as a Hash.
    def self.wrap(*args, **kwargs, &block)
      gzip = kwargs.empty? ? new(*args) : new(*args, **kwargs)
      return gzip unless block

      begin
        yield gzip
      ensure
        gzip.close unless gzip.closed?
      end
    end

    # A closed stream refuses its header fields, as CRuby's does.
    def mtime
      check_closed
      @mtime
    end

    def mtime=(time)
      @mtime = time
    end

    def name
      check_closed
      @name
    end

    def name=(name)
      @name = name
    end

    alias orig_name name
    alias orig_name= name=

    def comment
      check_closed
      @comment
    end

    def comment=(comment)
      @comment = comment
    end

    def close
      @closed = true
      self
    end

    def closed?
      @closed
    end

    def inspect
      "#<#{self.class}>"
    end

    private

    def check_closed
      ::Kernel.raise ::Zlib::GzipFile::Error, 'closed gzip stream' if @closed
    end
  end

  # Reads a gzip stream. The whole input is taken from the wrapped IO and
  # inflated at once, then served from the buffer. The read position is the
  # logical one CRuby reports - it counts the ungot bytes back and goes
  # negative at the start of the stream - while @mark is the physical cursor
  # into the inflated data.
  class GzipReader < GzipFile
    def initialize(io, external_encoding: nil, encoding: nil)
      super()
      @io = io
      @external_encoding = external_encoding || encoding
      data = ::String === io ? io : io.read(nil)
      data = '' if data.nil?
      @mtime = self.class.gzip_mtime(data)
      @mark = 0
      @lineno = 0
      @unget = []
      @data = `$gunzip_buf($buffer(#{data}))`
    end

    # The bytes read so far, as the characters of the encoding the stream was
    # opened with. An Opal String cannot carry bytes under a foreign tag - a
    # force_encoding only retags, so the bytes of a UTF-8 stream would read back
    # one character per byte - so the bytes go through IO::Buffer into the
    # encoding's own decoder, which is how every other byte-to-character
    # boundary in Opal is crossed (IO::Buffer#for has to copy, unlike CRuby's).
    def tag(string)
      encoding = @external_encoding
      return string if encoding.nil?
      # RubyGems and these specs pass the encoding's name as often as the
      # Encoding object, and Encoding#decode only lives on the object.
      encoding = Encoding.find(encoding) if String === encoding
      encoding.decode IO::Buffer.for(string)
    end

    # The mtime a gzip stream carries, in its fourth to seventh bytes.
    def self.gzip_mtime(data)
      bytes = data.bytes
      return nil if bytes.length < 8
      seconds = bytes[4] | (bytes[5] << 8) | (bytes[6] << 16) | (bytes[7] << 24)
      ::Time.at(seconds)
    end

    attr_accessor :lineno

    def size
      `#{@data}.length`
    end

    def read(length = nil, outbuf = nil)
      if length
        ::Kernel.raise ::ArgumentError, "negative length #{length} given" if length < 0
        return `$binary_string(Buffer.alloc(0))` if length == 0
      elsif eof?
        # Reading to the end of a stream that is already at it answers the
        # empty string; only a positive length answers nil for nothing left.
        return `$binary_string(Buffer.alloc(0))`
      end
      return nil if eof?
      count = length.nil? ? `#{@data}.length + #{unget_length} - #{@mark}` : length
      result = tag(`$binary_string(#{take(count)})`)
      return outbuf.replace(result) if outbuf
      result
    end

    def readpartial(maxlen, outbuf = nil)
      ::Kernel.raise ::EOFError if eof?
      read(maxlen, outbuf)
    end

    # The next whole character: one byte under the binary default, the lead
    # byte's count of bytes under UTF-8.
    def getc
      return nil if eof?
      byte = read_byte
      bytes = [byte]
      encoding = @external_encoding
      if encoding && encoding_name(encoding) == 'UTF-8' && (byte || 0) >= 0xC0
        need = (byte || 0) < 0xE0 ? 2 : (byte || 0) < 0xF0 ? 3 : 4
        while bytes.length < need
          b = read_byte
          break if b.nil?
          bytes << b
        end
      end
      tag(`$binary_string(Buffer.from(#{bytes}))`)
    end

    def getbyte
      read_byte
    end

    def each_byte
      return to_enum(:each_byte) unless block_given?
      while (byte = getbyte)
        yield byte
      end
      self
    end

    def each_char
      return to_enum(:each_char) unless block_given?
      while (char = getc)
        yield char
      end
      self
    end

    def gets(sep = $/)
      return read(nil) if sep.nil?
      return gets_paragraph if sep == ''
      return nil if eof?
      @lineno += 1
      bytes = []
      sep_byte = sep.ord
      loop do
        byte = read_byte
        break if byte.nil?
        bytes << byte
        break if byte == sep_byte
      end
      return nil if bytes.empty?
      tag(`$binary_string(Buffer.from(#{bytes}))`)
    end

    # Paragraph mode, as the gzip reader has it (its IO's gets differs):
    # leading empty lines are skipped; the returned paragraph ends after the
    # first empty line, but any further newlines that follow are drained -
    # they never reach a later read (probed: "a\n\n\nb\n".gets("") answers
    # "a\n\n" and the next gets answers "b\n").
    def gets_paragraph
      return nil if eof?
      byte = read_byte
      while byte == 10
        byte = read_byte
      end
      return nil if byte.nil?
      bytes = [byte]
      until byte == 10 && bytes.length >= 2 && bytes[-2] == 10
        byte = read_byte
        break if byte.nil?
        bytes << byte
      end
      if byte == 10
        nxt = nil
        loop do
          nxt = read_byte
          break if nxt.nil?
          break unless nxt == 10
        end
        ungetbyte(nxt) unless nxt.nil?
      end
      return nil if bytes.empty?
      @lineno += 1
      tag(`$binary_string(Buffer.from(#{bytes}))`)
    end

    def each_line(sep = $/)
      return to_enum(:each_line) unless block_given?
      while (line = gets(sep))
        yield line
      end
      self
    end

    alias each each_line

    # One byte pushed back onto the stream; pos follows it back, even past
    # the start of the stream (CRuby's pos goes negative).
    def ungetbyte(byte)
      byte = byte.ord unless ::Integer === byte
      @unget.unshift(byte & 0xff)
      nil
    end

    # The whole string's bytes go back and pos counts all of them: CRuby's
    # ungetc takes a codepoint or a String of any length, and an empty
    # string changes nothing.
    def ungetc(char)
      char = char.chr if ::Integer === char
      return nil if char == ''
      char.bytes.reverse_each { |byte| @unget.unshift(byte) }
      nil
    end

    def eof?
      @mark >= `#{@data}.length` && @unget.empty?
    end

    alias eof eof?

    # The logical position: the data cursor minus the bytes pushed back over
    # it, which can go negative at the start of the stream.
    def pos
      @mark - @unget.length
    end

    alias tell pos

    def rewind
      @io.seek(0) if @io.respond_to?(:seek)
      @mark = 0
      @lineno = 0
      @unget = []
      0
    end

    def seek(offset, whence = ::IO::SEEK_SET)
      target = case whence
      when ::IO::SEEK_SET then offset
      when ::IO::SEEK_CUR then pos + offset
      when ::IO::SEEK_END then `#{@data}.length` + offset
      else ::Kernel.raise ::ArgumentError, "invalid whence: #{whence.inspect}"
      end
      @mark = target
      @unget = []
      0
    end

    def finish
      close
    end

    private

    def encoding_name(encoding)
      ::String === encoding ? encoding : encoding.name
    end

    # Takes the next byte: an ungot one first, then the data buffer.
    def read_byte
      return @unget.shift unless @unget.empty?
      return nil if @mark >= `#{@data}.length`
      byte = `#{@data}[#{@mark}]`
      @mark += 1
      byte
    end

    def unget_length
      @unget.length
    end

    # Takes the next count bytes, ungot ones first, and moves the cursor.
    def take(count)
      bytes = []
      bytes << @unget.shift while !@unget.empty? && bytes.length < count
      buffer = `Buffer.from(#{bytes})`
      rest = count - `buffer.length`
      return buffer unless rest > 0
      slice = `#{@data}.subarray(#{@mark}, #{@mark} + #{rest})`
      @mark += `slice.length`
      `Buffer.concat([#{buffer}, #{slice}])`
    end
  end

  # Writes a gzip stream. The data is collected and compressed when the writer
  # is closed, which is what a .gem or a log file needs.
  class GzipWriter < GzipFile
    def initialize(io, level = DEFAULT_COMPRESSION, strategy = DEFAULT_STRATEGY)
      super()
      @io = io
      @level = level
      @strategy = strategy
      @data = []
      @mtime = ::Time.now
      @header_written = false
    end

    attr_accessor :level, :strategy

    # The header fields must be set before the first write, the point where
    # node:zlib's gzipSync would already have written the header.
    def mtime=(time)
      if @header_written
        ::Kernel.raise ::Zlib::GzipFile::Error, 'header is already written'
      end
      @mtime = ::Integer === time ? ::Time.at(time) : time
    end

    def write(string)
      string = string.to_s
      @header_written = true
      @data << `$buffer(#{string})`
      string.length
    end

    def <<(string)
      write(string)
      self
    end

    def print(*args)
      args.each { |arg| write(arg) }
      nil
    end

    def puts(*args)
      args.each do |arg|
        string = arg.to_s
        write(string)
        write("\n") unless string.end_with?("\n")
      end
      nil
    end

    # Writes the compressed stream and detaches from the IO; the IO stays open.
    # node's gzipSync ignores its mtime option (zlib-ng), so the header's
    # MTIME field is stamped after the fact - the field takes part in no
    # checksum, so writing it into the finished member is exactly right.
    def finish
      return self if @finished
      @finished = true
      buffer = `$gzip_buf(Buffer.concat(#{@data}), #{level})`
      stamp = mtime_seconds
      `if (#{stamp}) #{buffer}.writeUInt32LE(#{stamp} >>> 0, 4)`
      @io.write(`$binary_string(#{buffer})`)
      @data = []
      self
    end

    def close
      finish
      @io.close if @io.respond_to?(:close)
      super
    end

    private

    def mtime_seconds
      @mtime.nil? ? 0 : ::Integer === @mtime ? @mtime : @mtime.to_i
    end
  end
end
