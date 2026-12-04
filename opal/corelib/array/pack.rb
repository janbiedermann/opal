# helpers: coerce_to
# backtick_javascript: true

require 'corelib/pack_unpack/format_string_parser'

class ::Array
  %x{
    // Format Parser
    var eachDirectiveAndCount = Opal.PackUnpack.eachDirectiveAndCount;

    function identityFunction(value) { return value; }

    function utf8BytesToUtf16LEString(bytes) {
      var str = String.fromCharCode.apply(null, bytes), out = "", i = 0, len = str.length, c, char2, char3;
      while (i < len) {
        c = str.charCodeAt(i++);
        switch (c >> 4) {
          case 0:
          case 1:
          case 2:
          case 3:
          case 4:
          case 5:
          case 6:
          case 7:
            // 0xxxxxxx
            out += str[i - 1];
            break;
          case 12:
          case 13:
            // 110x xxxx 10xx xxxx
            char2 = str.charCodeAt(i++);
            out += String.fromCharCode(((c & 0x1F) << 6) | (char2 & 0x3F));
            break;
          case 14:
            // 1110 xxxx10xx xxxx10xx xxxx
            char2 = str.charCodeAt(i++);
            char3 = str.charCodeAt(i++);
            out += String.fromCharCode(((c & 0x0F) << 12) | ((char2 & 0x3F) << 6) | ((char3 & 0x3F) << 0));
            break;
        }
      }
      return out;
    }

    function asciiBytesToUtf16LEString(bytes) {
      return String.fromCharCode.apply(null, bytes);
    }

    function wordToBytes(word, bigEndian) {
      // the four bytes of the 32-bit two's complement pattern of word,
      // in storage order (a negative word shifts through the sign, which
      // is the two's complement byte pattern of its low 32 bits)
      var bytes = [word & 255, (word >> 8) & 255, (word >> 16) & 255, (word >> 24) & 255];
      return bigEndian ? bytes.reverse() : bytes;
    }

    function intItemBytes(item, bytesCount, bigEndian) {
      if (bytesCount > 4) {
        // Beyond 32 bits the shift loop truncates the value; take exact
        // 32-bit halves out of it with floor division instead. A negative
        // item lands on CRuby's two's complement wrap directly.
        var hi = Math.floor(item / 4294967296),
            lo = item - hi * 4294967296;
        if (bigEndian)
          return wordToBytes(hi, true).concat(wordToBytes(lo, true));
        return wordToBytes(lo, false).concat(wordToBytes(hi, false));
      }

      var result = [];
      for (var i = 0; i < bytesCount; i++) {
        // floor over a power of 256 keeps the byte even for values beyond
        // 32 bits, where CRuby's pack takes the low bits anyway
        result.push(Math.floor(item / Math.pow(256, bigEndian ? bytesCount - 1 - i : i)) & 255);
      }
      return result;
    }

    function asciiStringFromUnsignedInt(bytes, callback, bigEndian) {
      return function(data) {
        var buffer = callback(data);

        return buffer.map(function(item) {
          return asciiBytesToUtf16LEString(intItemBytes(item, bytes, bigEndian));
        });
      }
    }

    function asciiStringFromSignedInt(bytes, callback, bigEndian) {
      return function(data) {
        var buffer = callback(data);

        return buffer.map(function(item) {
          return asciiBytesToUtf16LEString(intItemBytes(item, bytes, bigEndian));
        });
      }
    }

    function toInt(callback) {
      return function(data) {
        var buffer = callback(data);

        return buffer.map(function(item) {
          return $coerce_to(item, #{::Integer}, 'to_int')
        });
      }
    }

    function ToStr(callback) {
      return function(data) {
        var buffer = callback(data);

        return buffer.map(function(item) {
          return $coerce_to(item, #{::String}, 'to_str')
        });
      }
    }

    function toFloat(callback) {
      return function(data) {
        var buffer = callback(data);

        return buffer.map(function(item) {
          if (!Opal.is_a(item, Opal.Numeric)) {
            #{::Kernel.raise ::TypeError, "can't convert Object into Float"};
          }
          return $coerce_to(item, #{::Float}, 'to_f');
        });
      }
    }

    var hostLittleEndian = (function() {
      var uint32 = new Uint32Array([0x11223344]);
      return new Uint8Array(uint32.buffer)[0] === 0x44;
    })();

    function asciiStringFromFloat(bytes, little, callback) {
      return function(data) {
        var buffer = callback(data);

        return buffer.map(function(item) {
          var arr = new ArrayBuffer(bytes);
          var view = new DataView(arr);
          if (bytes === 4) {
            view.setFloat32(0, item, little);
          } else {
            view.setFloat64(0, item, little);
          }
          var uint8 = new Uint8Array(arr);
          return asciiBytesToUtf16LEString(Array.from(uint8));
        });
      }
    }

    // CRuby's pack('U') answers the classic UTF-8 bit layout for code
    // points past 0x10FFFF: 5 and 6 byte heads (F8/FD), up to 0x7FFFFFFF.
    function utf8BytesExtended(cp) {
      var width, head;
      if (cp < 0x800) { width = 2; head = 0xC0; }
      else if (cp < 0x10000) { width = 3; head = 0xE0; }
      else if (cp < 0x200000) { width = 4; head = 0xF0; }
      else if (cp < 0x4000000) { width = 5; head = 0xF8; }
      else if (cp <= 0x7fffffff) { width = 6; head = 0xFC; }
      else return null;
      var bytes = new Array(width);
      for (var i = width - 1; i >= 1; i--) {
        bytes[i] = 0x80 | (cp & 0x3F);
        cp >>= 6;
      }
      bytes[0] = head | cp;
      return bytes;
    }

    function fromCodePoint(callback) {
      return function(data) {
        var buffer = callback(data);
        return buffer.map(function(item) {
          if (typeof item !== 'number') {
            #{::Kernel.raise ::TypeError, "can't convert to Integer (to_int gives #{`String(typeof item)`})"};
          }
          if (item < 0 || item > 0x7fffffff) {
            #{::Kernel.raise ::RangeError, 'pack(U): value out of range'};
          }
          if (item <= 0x10ffff) {
            try {
              return String.fromCodePoint(item);
            } catch (error) {
              if (error instanceof RangeError) {
                #{::Kernel.raise ::RangeError, 'pack(U): value out of range'};
              }
              throw error;
            }
          }
          return asciiBytesToUtf16LEString(utf8BytesExtended(item));
        });
      }
    }

    function joinChars(callback) {
      return function(data) {
        var buffer = callback(data);
        return buffer.join('');
      }
    }

    // Opal's $coerce_to answers whatever #to_str returns, so require the
    // String here (CRuby's rb_check_convert_type checks the result too).
    function stringFromToStr(source) {
      var str = $coerce_to(source, #{::String}, 'to_str');
      if (!(typeof str === 'string' || (str && str.$$is_string)))
        #{::Kernel.raise ::TypeError, "can't convert #{`source.$$class.$name()`} to String"};
      return str;
    }

    function readOneString(buffer) {
      if (buffer.length === 0) {
        #{::Kernel.raise ::ArgumentError, 'too few arguments'};
      }
      return { chunk: [stringFromToStr(buffer[0])], rest: buffer.slice(1) };
    }

    // B/b/H/h read their source through to_str but answer zeros for a nil
    // element, where u/m raise the TypeError (CRuby's two string readers).
    function readOneStringNilEmpty(buffer) {
      if (buffer.length === 0) {
        #{::Kernel.raise ::ArgumentError, 'too few arguments'};
      }
      var source = buffer[0];
      if (source === nil || source === undefined) source = '';
      return { chunk: [stringFromToStr(source)], rest: buffer.slice(1) };
    }

    // 'M' is the one string directive that reads to_s rather than to_str:
    // numbers, nil and every other object encode through their
    // String representation.
    function readOneToS(buffer) {
      if (buffer.length === 0) {
        #{::Kernel.raise ::ArgumentError, 'too few arguments'};
      }
      var source = buffer[0], str;
      if (source === nil || source === undefined) str = '';
      else if (source.$$is_string) str = source;
      else {
        str = source['$to_s'] ? source.$to_s() : String(source);
        if (typeof str !== 'string' && !(str && str.$$is_string))
          str = String(str);
      }
      return { chunk: [str], rest: buffer.slice(1) };
    }

    // CRuby's H/h nibble of a character: hex digits answer their value,
    // every other character answers (toupper(c) - '0' - 7) within A-Z and
    // (c - '0') outside it, all wrapped to four bits.
    function hexNibble(c) {
      if (c >= 0x61 && c <= 0x7a) c -= 0x20;
      if (c >= 0x41 && c <= 0x5a) return (c - 0x37) & 15;
      return (c - 0x30) & 15;
    }

    function charCodes(str) {
      var codes = [];
      for (var i = 0; i < str.length; i++) codes.push(str.charCodeAt(i));
      return codes;
    }

    // B/b: each source character answers its low bit; count asks for that
    // many bits. Once the string runs out, each further output byte eats
    // two of the remaining count (CRuby's padding loop).
    function packBits(str, count, lowFirst) {
      var len = str.length,
          used = count === Infinity ? len : Math.min(len, count),
          bytes = [],
          i = 0,
          remaining = used;

      while (remaining > 0) {
        var c = 0, take = Math.min(8, remaining);
        for (var k = 0; k < take; k++) {
          c |= (str.charCodeAt(i++) & 1) << (lowFirst ? k : 7 - k);
        }
        bytes.push(c);
        remaining -= 8;
      }

      var excess = count === Infinity ? 0 : count - used;
      while (excess > 0) {
        bytes.push(0);
        excess -= 2;
      }
      return bytes;
    }

    function packHex(str, count, lowFirst) {
      var len = str.length,
          used = count === Infinity ? len : Math.min(len, count),
          bytes = [],
          i = 0,
          remaining = used;

      while (remaining > 0) {
        var first = hexNibble(str.charCodeAt(i++));
        remaining--;
        var second = 0;
        if (remaining > 0) {
          second = hexNibble(str.charCodeAt(i++));
          remaining--;
        }
        bytes.push(lowFirst ? ((second & 15) << 4) | (first & 15) :
                              ((first & 15) << 4) | (second & 15));
      }

      // the zero-padded nibble of an odd last byte costs two of count;
      // the leftover then asks ceil(half) more zero bytes (CRuby's loop)
      var excess = count === Infinity ? 0 : count - used - (used % 2);
      while (excess > 0) {
        bytes.push(0);
        excess -= 2;
      }
      return bytes;
    }

    // A uuencoded segment: the length byte as a printable character, then
    // four six-bit groups per three bytes. CRuby prints 96 (a backquote)
    // for any group whose value is zero (and for the groups past the end
    // of the input), not the printable encoding of zero.
    function uuChar(value) {
      return String.fromCharCode(value === 0 ? 96 : value + 32);
    }

    function uuEncode(str, count) {
      var lineBytes = uuLineBytes(count),
          out = '',
          pos = 0;

      while (pos < str.length) {
        var seg = Math.min(lineBytes, str.length - pos),
            end = pos + seg;
        out += String.fromCharCode(32 + seg);
        for (var i = pos; i < end; i += 3) {
          var c1 = str.charCodeAt(i),
              has2 = i + 1 < end,
              has3 = i + 2 < end,
              c2 = has2 ? str.charCodeAt(i + 1) : 0,
              c3 = has3 ? str.charCodeAt(i + 2) : 0;
          out += uuChar(c1 >> 2);
          out += uuChar(((c1 & 3) << 4) | (c2 >> 4));
          out += has2 ? uuChar(((c2 & 15) << 2) | (c3 >> 6)) : '`';
          out += has3 ? uuChar(c3 & 63) : '`';
        }
        out += '\n';
        pos = end;
      }
      return out;
    }

    // u and m count bytes per line, rounded down to groups of three
    // (u7 answers six-byte lines); no count, '*', or a count of two or
    // less asks for the default of 45.
    function uuLineBytes(count) {
      if (count === Infinity) return 45;
      count -= count % 3;
      return count <= 1 ? 45 : count;
    }

    var base64Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

    function base64EncodeBytes(bytes) {
      var out = '';
      for (var i = 0; i < bytes.length; i += 3) {
        var b0 = bytes[i],
            has1 = i + 1 < bytes.length,
            has2 = i + 2 < bytes.length,
            b1 = has1 ? bytes[i + 1] : 0,
            b2 = has2 ? bytes[i + 2] : 0;
        out += base64Alphabet.charAt(b0 >> 2);
        out += base64Alphabet.charAt(((b0 & 3) << 4) | (b1 >> 4));
        out += has1 ? base64Alphabet.charAt(((b1 & 15) << 2) | (b2 >> 6)) : '=';
        out += has2 ? base64Alphabet.charAt(b2 & 63) : '=';
      }
      return out;
    }

    function base64EncodeLines(str, count) {
      if (count === 0) {
        // m0 is the strict single line: no wrapping, no trailing newline.
        return base64EncodeBytes(charCodes(str));
      }
      var lineBytes = uuLineBytes(count),
          out = '',
          pos = 0;
      while (pos < str.length) {
        var end = Math.min(pos + lineBytes, str.length);
        out += base64EncodeBytes(charCodes(str.slice(pos, end))) + '\n';
        pos = end;
      }
      return out;
    }

    // MIME quoted-printable: printable bytes pass through (except '='),
    // everything else prints as "=XX"; soft breaks ("=\n") land once the
    // line passes the cap (the default is 72), before a literal newline
    // that follows a space or tab, and at the end of a line-terminated
    // non-empty result.
    function qpEncode(str, count) {
      var cap = (count === Infinity || count <= 1) ? 72 : count,
          out = '',
          lineLen = 0,
          last = -1;

      for (var i = 0; i < str.length; i++) {
        var c = str.charCodeAt(i);
        if (c === 10) {
          if (last === 32 || last === 9) out += '=\n';
          out += '\n';
          lineLen = 0;
          last = 10;
        } else {
          var unit;
          if (c === 9 || c === 32 || (c >= 33 && c <= 126 && c !== 61)) {
            unit = String.fromCharCode(c);
          } else {
            unit = '=' + (c < 16 ? '0' : '') + c.toString(16).toUpperCase();
          }
          out += unit;
          lineLen += unit.length;
          last = c;
          if (lineLen > cap) {
            out += '=\n';
            lineLen = 0;
          }
        }
      }

      if (lineLen > 0) out += '=\n';
      return out;
    }

    var handlers = {
      // Integer
      'C': joinChars(asciiStringFromUnsignedInt(1, toInt(identityFunction))),
      'S': joinChars(asciiStringFromUnsignedInt(2, toInt(identityFunction))),
      'L': joinChars(asciiStringFromUnsignedInt(4, toInt(identityFunction))),
      'I': joinChars(asciiStringFromUnsignedInt(4, toInt(identityFunction))),
      'Q': joinChars(asciiStringFromUnsignedInt(8, toInt(identityFunction))),
      'J': null,

      'S>': joinChars(asciiStringFromUnsignedInt(2, toInt(identityFunction), true)),
      'L>': joinChars(asciiStringFromUnsignedInt(4, toInt(identityFunction), true)),
      'Q>': joinChars(asciiStringFromUnsignedInt(8, toInt(identityFunction), true)),
      'I>': joinChars(asciiStringFromUnsignedInt(4, toInt(identityFunction), true)),

      'c': joinChars(asciiStringFromSignedInt(1, toInt(identityFunction))),
      's': joinChars(asciiStringFromSignedInt(2, toInt(identityFunction))),
      'l': joinChars(asciiStringFromSignedInt(4, toInt(identityFunction))),
      'i': joinChars(asciiStringFromSignedInt(4, toInt(identityFunction))),
      'q': joinChars(asciiStringFromSignedInt(8, toInt(identityFunction))),
      'j': null,

      's>': joinChars(asciiStringFromSignedInt(2, toInt(identityFunction), true)),
      'l>': joinChars(asciiStringFromSignedInt(4, toInt(identityFunction), true)),
      'i>': joinChars(asciiStringFromSignedInt(4, toInt(identityFunction), true)),
      'q>': joinChars(asciiStringFromSignedInt(8, toInt(identityFunction), true)),

      'n': null,
      'N': null,
      'v': null,
      'V': null,

      'U': joinChars(fromCodePoint(toInt(identityFunction))),
      'w': function(data) {
        var out = '';
        for (var j = 0; j < data.length; j++) {
          var item = $coerce_to(data[j], #{::Integer}, 'to_int');
          if (item < 0)
            #{::Kernel.raise ::ArgumentError, "can't compress negative numbers"};
          if (item === 0) {
            out += '\x00';
            continue;
          }
          var groups = [];
          do {
            groups.unshift(item % 128);
            item = Math.floor(item / 128);
          } while (item > 0);
          groups[groups.length - 1] &= 127;
          for (var i = 0; i < groups.length - 1; i++) groups[i] |= 0x80;
          out += asciiBytesToUtf16LEString(groups);
        }
        return out;
      },

      // Ruby 4.1's LEB128 family. Values beyond 2**53 keep their exact
      // double bits through BigInt (Opal's Integers are doubles, and the
      // spec's oversized literals round the same way at parse).
      'R': function(data) {
        var out = '';
        for (var j = 0; j < data.length; j++) {
          var item = $coerce_to(data[j], #{::Integer}, 'to_int');
          if (item < 0)
            #{::Kernel.raise ::ArgumentError, "can't encode negative numbers in ULEB128"};
          var value = BigInt(item), groups = [];
          do {
            groups.push(Number(value % BigInt(128)) | 0x80);
            value = value / BigInt(128);
          } while (value > BigInt(0));
          groups[groups.length - 1] &= 127;
          out += asciiBytesToUtf16LEString(groups);
        }
        return out;
      },

      'r': function(data) {
        var out = '';
        for (var j = 0; j < data.length; j++) {
          var item = $coerce_to(data[j], #{::Integer}, 'to_int');
          var value = BigInt(item), groups = [];
          for (;;) {
            // BigInt's >> is the arithmetic shift SLEB128 needs
            var b = Number(value & BigInt(127));
            value >>= BigInt(7);
            var done = (value === BigInt(0) && (b & 0x40) === 0) ||
                       (value === BigInt(-1) && (b & 0x40) !== 0);
            groups.push(done ? b : b | 0x80);
            if (done) break;
          }
          out += asciiBytesToUtf16LEString(groups);
        }
        return out;
      },

      'x': function(chunk) {
        return asciiBytesToUtf16LEString(chunk);
      },

      // Float
      'D': joinChars(asciiStringFromFloat(8, hostLittleEndian, toFloat(identityFunction))),
      'd': joinChars(asciiStringFromFloat(8, hostLittleEndian, toFloat(identityFunction))),
      'F': joinChars(asciiStringFromFloat(4, hostLittleEndian, toFloat(identityFunction))),
      'f': joinChars(asciiStringFromFloat(4, hostLittleEndian, toFloat(identityFunction))),
      'E': joinChars(asciiStringFromFloat(8, true, toFloat(identityFunction))),
      'e': joinChars(asciiStringFromFloat(4, true, toFloat(identityFunction))),
      'G': joinChars(asciiStringFromFloat(8, false, toFloat(identityFunction))),
      'g': joinChars(asciiStringFromFloat(4, false, toFloat(identityFunction))),

      // String
      'A': joinChars(identityFunction),
      'a': joinChars(identityFunction),
      // Z pads like a (the reader's fallback) and '*' appends one NUL.
      'Z': function(data, count) {
        var s = data.join('');
        return count === Infinity ? s + '\x00' : s;
      },
      'B': function(data, count) {
        return asciiBytesToUtf16LEString(packBits(data[0], count, false));
      },
      'b': function(data, count) {
        return asciiBytesToUtf16LEString(packBits(data[0], count, true));
      },
      'H': function(data, count) {
        return asciiBytesToUtf16LEString(packHex(data[0], count, false));
      },
      'h': function(data, count) {
        return asciiBytesToUtf16LEString(packHex(data[0], count, true));
      },
      'u': function(data, count) {
        return uuEncode(data[0], count);
      },
      'M': function(data, count) {
        return qpEncode(data[0], count);
      },
      'm': function(data, count) {
        return base64EncodeLines(data[0], count);
      },

      'P': null,
      'p': null
    };

    function readNTimesFromBufferAndMerge(callback) {
      return function(buffer, count) {
        var chunk = [], chunkData;

        if (count === Infinity) {
          while (buffer.length > 0) {
            chunkData = callback(buffer);
            buffer = chunkData.rest;
            chunk = chunk.concat(chunkData.chunk);
          }
        } else {
          if (buffer.length < count) {
            #{::Kernel.raise ::ArgumentError, 'too few arguments'};
          }
          for (var i = 0; i < count; i++) {
            chunkData = callback(buffer);
            buffer = chunkData.rest;
            chunk = chunk.concat(chunkData.chunk);
          }
        }

        return { chunk: chunk, rest: buffer };
      }
    }

    function readItem(buffer) {
      var chunk = buffer.slice(0, 1);
      buffer = buffer.slice(1, buffer.length);
      return { chunk: chunk, rest: buffer };
    }

    function readNCharsFromTheFirstItemAndMergeWithFallback(fallback, callback) {
      return function(buffer, count) {
        var chunk = [], source = buffer[0];

        if (source === nil) {
          source = '';
        } else if (source === undefined) {
          #{::Kernel.raise ::ArgumentError, 'too few arguments'};
        } else {
          source = $coerce_to(source, #{::String}, 'to_str');
        }

        buffer = buffer.slice(1, buffer.length);

        function infiniteReeder() {
          var chunkData = callback(source);
          source = chunkData.rest;
          var subChunk = chunkData.chunk;

          if (subChunk.length === 1 && subChunk[0] === nil) {
            subChunk = []
          }

          chunk = chunk.concat(subChunk);
        }

        function finiteReeder() {
          var chunkData = callback(source);
          source = chunkData.rest;
          var subChunk = chunkData.chunk;

          if (subChunk.length === 0) {
            subChunk = [fallback];
          }

          if (subChunk.length === 1 && subChunk[0] === nil) {
            subChunk = [fallback];
          }

          chunk = chunk.concat(subChunk);
        }

        if (count === Infinity) {
          while (source.length > 0) {
            infiniteReeder();
          }
        } else {
          for (var i = 0; i < count; i++) {
            finiteReeder();
          }
        }

        return { chunk: chunk, rest: buffer };
      }
    }

    var readChunk = {
      // Integer
      'C': readNTimesFromBufferAndMerge(readItem),
      'S': readNTimesFromBufferAndMerge(readItem),
      'L': readNTimesFromBufferAndMerge(readItem),
      'I': readNTimesFromBufferAndMerge(readItem),
      'Q': readNTimesFromBufferAndMerge(readItem),
      'J': null,

      'S>': readNTimesFromBufferAndMerge(readItem),
      'L>': readNTimesFromBufferAndMerge(readItem),
      'I>': readNTimesFromBufferAndMerge(readItem),
      'Q>': readNTimesFromBufferAndMerge(readItem),

      'c': readNTimesFromBufferAndMerge(readItem),
      's': readNTimesFromBufferAndMerge(readItem),
      'l': readNTimesFromBufferAndMerge(readItem),
      'i': readNTimesFromBufferAndMerge(readItem),
      'q': readNTimesFromBufferAndMerge(readItem),
      'j': null,

      's>': readNTimesFromBufferAndMerge(readItem),
      'l>': readNTimesFromBufferAndMerge(readItem),
      'i>': readNTimesFromBufferAndMerge(readItem),
      'q>': readNTimesFromBufferAndMerge(readItem),

      'n': null,
      'N': null,
      'v': null,
      'V': null,

      'R': readNTimesFromBufferAndMerge(readItem),
      'r': readNTimesFromBufferAndMerge(readItem),

      'U': readNTimesFromBufferAndMerge(readItem),
      'w': readNTimesFromBufferAndMerge(readItem),
      'x': function(buffer, count) {
        if (count === Infinity) count = 0;
        return { chunk: new Array(count).fill(0), rest: buffer };
      },

      // Float
      'D': readNTimesFromBufferAndMerge(readItem),
      'd': readNTimesFromBufferAndMerge(readItem),
      'F': readNTimesFromBufferAndMerge(readItem),
      'f': readNTimesFromBufferAndMerge(readItem),
      'E': readNTimesFromBufferAndMerge(readItem),
      'e': readNTimesFromBufferAndMerge(readItem),
      'G': readNTimesFromBufferAndMerge(readItem),
      'g': readNTimesFromBufferAndMerge(readItem),

      // String
      'A': readNCharsFromTheFirstItemAndMergeWithFallback(" ", readItem),
      'a': readNCharsFromTheFirstItemAndMergeWithFallback("\x00", readItem),
      'Z': readNCharsFromTheFirstItemAndMergeWithFallback("\x00", readItem),
      'B': readOneStringNilEmpty,
      'b': readOneStringNilEmpty,
      'H': readOneStringNilEmpty,
      'h': readOneStringNilEmpty,
      'u': readOneString,
      'M': readOneToS,
      'm': readOneString,

      'P': null,
      'p': null
    };

    var autocompletion = {
      // Integer
      'C': false,
      'S': false,
      'L': false,
      'I': false,
      'Q': false,
      'J': null,

      'S>': false,
      'L>': false,
      'I>': false,
      'Q>': false,

      'c': false,
      's': false,
      'l': false,
      'i': false,
      'q': false,
      'j': null,

      's>': false,
      'l>': false,
      'i>': false,
      'q>': false,

      'n': null,
      'N': null,
      'v': null,
      'V': null,

      'R': false,
      'r': false,

      'U': false,
      'w': false,
      'x': false,
      '@': false,
      'X': false,

      // Float
      'D': false,
      'd': false,
      'F': false,
      'f': false,
      'E': false,
      'e': false,
      'G': false,
      'g': false,

      // String
      'A': false,
      'a': false,
      'Z': false,
      'B': false,
      'b': false,
      'H': false,
      'h': false,
      'u': false,
      'M': false,
      'm': false,

      'P': null,
      'p': null
    };

    function alias(existingDirective, newDirective) {
      readChunk[newDirective] = readChunk[existingDirective];
      handlers[newDirective] = handlers[existingDirective];
      autocompletion[newDirective] = autocompletion[existingDirective];
    }

    alias('S>', 'n');
    alias('L>', 'N');

    alias('S', 'v');
    alias('L', 'V');

    // j/J name the ssize_t/size_t family, 64-bit on this platform (the
    // sizes stdlib/rbconfig/sizeof declares). The parser folds the '!'/_'
    // spellings onto these keys: short/int native markers answer their
    // base width, and the long marker widens l/L onto q/Q.
    alias('q', 'j');
    alias('q>', 'j>');
    alias('Q', 'J');
    alias('Q>', 'J>');
  }

  def pack(format, buffer: nil)
    format = ::Opal.coerce_to!(format, ::String, :to_str)

    unless buffer.nil?
      unless buffer.is_a?(::String)
        ::Kernel.raise ::TypeError, "buffer must be String, not #{buffer.class}"
      end
      ::Kernel.raise ::FrozenError, "can't modify frozen #{buffer.class}: #{buffer.inspect}" if buffer.frozen?
    end

    %x{
      // output is one character per byte; pos is CRuby's output cursor,
      // moved back by X and set by @ (which pads with NULs when it lands
      // past the end). Bytes past the cursor stay until the next write
      // overwrites them and are cut at the end.
      var output = buffer === nil || buffer === undefined ? '' : buffer.valueOf(),
          pos = output.length,
          textOnly = true,
          hasU = false,
          elements = self.slice(0);

      function processChunk(directive, count) {
        var chunk,
            chunkReader = readChunk[directive];

        if (chunkReader == null) {
          #{::Kernel.raise "Unsupported pack directive #{`directive`.inspect} (no chunk reader defined)"}
        }

        var chunkData = chunkReader(elements, count);
        chunk = chunkData.chunk;
        elements = chunkData.rest;

        var handler = handlers[directive];

        if (handler == null) {
          #{::Kernel.raise "Unsupported pack directive #{`directive`.inspect} (no handler defined)"}
        }

        return handler(chunk, count);
      }

      eachDirectiveAndCount(format, 'pack', function(directive, count, align) {
        if (directive === '@') {
          // '@*' cuts to the start of the output (CRuby's UNLIMITED count
          // lands the cursor at zero); '@!N' (Ruby 4.1) seeks to the next
          // byte boundary multiple of N at or after the cursor.
          var target = count === Infinity ? 0 : count;
          if (align != null) target = pos % align === 0 ? pos : pos + (align - (pos % align));
          while (output.length < target) output += '\x00';
          pos = target;
          return;
        }

        if (directive === 'x' && align != null) {
          // 'x!N' pads with NULs until the cursor sits on an N-byte
          // boundary (Ruby 4.1); it carries no count.
          textOnly = false;
          if (pos % align !== 0) {
            var pad = align - (pos % align);
            output = output.slice(0, pos) + '\x00'.repeat(pad);
            pos += pad;
          }
          return;
        }

        if (directive === 'X') {
          if (count !== Infinity) {
            pos -= count;
            if (pos < 0) {
              #{::Kernel.raise ::ArgumentError, 'X outside of string'};
            }
          }
          return;
        }

        // U/u/M/m answer text, everything else bytes; a buffer keeps its
        // own encoding and never takes the binary tag.
        if (directive === 'U') hasU = true;
        if (directive !== 'U' && directive !== 'u' && directive !== 'M' && directive !== 'm')
          textOnly = false;

        var part = processChunk(directive, count);

        if (part.length > 0) {
          output = output.slice(0, pos) + part;
          pos += part.length;
        }
      });

      output = output.slice(0, pos);

      if (buffer !== nil && buffer !== undefined) {
        // CRuby rewrites the buffer String in place and answers that very
        // object; a legal buffer is always a boxed String here (literals
        // are frozen and hit the FrozenError guard above), so the write
        // goes through the same $$chars seam as IO#read's out_string.
        Opal.set_string_data(buffer, output);
        return buffer;
      }

      if (textOnly) {
        if (hasU) {
          return output;
        }
        return Opal.str(output, Opal.Encoding.US_ASCII);
      }
      return Opal.str(output, "binary");
    }
  end
end
