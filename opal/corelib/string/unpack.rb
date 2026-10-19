# backtick_javascript: true
# helpers: str

require 'corelib/pack_unpack/format_string_parser'

class ::String
  %x{
    // Format Parser
    var eachDirectiveAndCount = Opal.PackUnpack.eachDirectiveAndCount;

    // The format of unpack, without its comments, its whitespace and its
    // NUL bytes. Formats are short, so scanning one costs less than the
    // regular expressions that would remove those parts.
    function clean_unpack_format(format, strip_comments) {
      var i = 0, length = format.length, code, out = null;

      for (; i < length; i++) {
        code = format.charCodeAt(i);
        if (code === 0 || code === 32 || (code >= 9 && code <= 13) || (strip_comments && code === 35)) {
          out = format.slice(0, i);
          break;
        }
      }

      if (out === null) return format;

      for (; i < length; i++) {
        code = format.charCodeAt(i);
        if (strip_comments && code === 35) {
          // A comment ends before the next line break, which is whitespace.
          while (i < length && format.charCodeAt(i) !== 10) i++;
          i--;
        } else if (code !== 0 && code !== 32 && (code < 9 || code > 13)) {
          out += format[i];
        }
      }

      return out;
    }

    function flattenArray(callback) {
      return function(data) {
        var array = callback(data);
        return #{`array`.flatten};
      }
    }

    function mapChunksToWords(callback, signed) {
      return function(data) {
        var chunks = callback(data);

        return chunks.map(function(chunk) {
          chunk = chunk.reverse();

          // Eight-byte chunks combine as two exact 32-bit halves: the
          // iterative mul-add would round every intermediate, and beyond
          // 2^53 the answer lands on another double than the integer
          // literal of the same value rounds to.
          if (chunk.length === 8) {
            var hi = chunk[0] * 16777216 + chunk[1] * 65536 + chunk[2] * 256 + chunk[3],
                lo = chunk[4] * 16777216 + chunk[5] * 65536 + chunk[6] * 256 + chunk[7];
            if (signed && hi >= 2147483648) hi -= 4294967296;
            return hi * 4294967296 + lo;
          }

          return chunk.reduce(function(result, singleByte) {
            return result * 256 + singleByte;
          }, 0);
        });
      }
    }

    function chunkBy(chunkSize, callback) {
      return function(data) {
        var array = callback(data),
            chunks = [],
            chunksCount = (array.length / chunkSize);

        for (var i = 0; i < chunksCount; i++) {
          var chunk = array.splice(0, chunkSize);
          if (chunk.length === chunkSize) {
            chunks.push(chunk);
          }
        }

        return chunks;
      }
    }

    function toNByteSigned(bytesCount, callback) {
      return function(data) {
        var unsignedBits = callback(data),
            bitsCount = bytesCount * 8,
            limit = Math.pow(2, bitsCount);

        return unsignedBits.map(function(n) {
          if (n >= limit / 2) {
            n -= limit;
          }

          return n;
        });
      }
    }

    // The decoded string directives yield binary (raw byte) strings, like
    // CRuby's String#unpack; the joined chars are the bytes themselves.
    function asBinary(callback) {
      return function(data) {
        return $str(callback(data), 'BINARY');
      }
    }

    // B/b/H/h answer bit and nibble characters, all 7-bit: CRuby tags
    // those results US-ASCII.
    function asAscii(callback) {
      return function(data) {
        return $str(callback(data), 'US-ASCII');
      }
    }

    function bytesToAsciiChars(callback) {
      return function(data) {
        var bytes = callback(data);

        return bytes.map(function(singleByte) {
          return String.fromCharCode(singleByte);
        });
      }
    }

    function joinChars(callback) {
      return function(data) {
        var chars = callback(data);
        return chars.join('');
      }
    }

    var hostLittleEndian = (function() {
      var uint32 = new Uint32Array([0x11223344]);
      return new Uint8Array(uint32.buffer)[0] === 0x44;
    })();

    function bytesToFloat(bytes, little, size) {
      var view = new DataView(new ArrayBuffer(size));
      for (var i = 0; i < size; i++) {
        view.setUint8(i, bytes[i]);
      }
      return size === 4 ? view.getFloat32(0, little) : view.getFloat64(0, little);
    }

    function mapChunksToFloat(size, little, callback) {
      return function(data) {
        var chunks = chunkBy(size, callback)(data);
        return chunks.map(function(chunk) {
          return bytesToFloat(chunk, little, size);
        });
      }
    }

    function wrapIntoArray(callback) {
      return function(data) {
        var object = callback(data);
        return [object];
      }
    }

    function filterTrailingChars(chars) {
      var charCodesToFilter = chars.map(function(s) { return s.charCodeAt(0); });

      return function(callback) {
        return function(data) {
          var charCodes = callback(data);

          while (charCodesToFilter.indexOf(charCodes[charCodes.length - 1]) !== -1) {
            charCodes = charCodes.slice(0, charCodes.length - 1);
          }

          return charCodes;
        }
      }
    }

    var filterTrailingZerosAndSpaces = filterTrailingChars(["\u0000", " "]);

    function invertChunks(callback) {
      return function(data) {
        var chunks = callback(data);

        return chunks.map(function(chunk) {
          return chunk.reverse();
        });
      }
    }

    function uudecode(callback) {
      return function(data) {
        var bytes = callback(data);

        var stop = false;
        var i = 0, length = 0;

        var result = [];

        do {
          if (i < bytes.length) {
            var n = bytes[i] - 32 & 0x3F;

            ++i;

            if (bytes[i] === 10) {
              continue;
            }

            if (n > 45) {
              return '';
            }

            length += n;

            while (n > 0) {
              var c1 = bytes[i];
              var c2 = bytes[i + 1];
              var c3 = bytes[i + 2];
              var c4 = bytes[i + 3];

              var b1 = (c1 - 32 & 0x3F) << 2 | (c2 - 32 & 0x3F) >> 4;
              var b2 = (c2 - 32 & 0x3F) << 4 | (c3 - 32 & 0x3F) >> 2;
              var b3 = (c3 - 32 & 0x3F) << 6 | c4 - 32 & 0x3F;

              result.push(b1 & 0xFF);
              result.push(b2 & 0xFF);
              result.push(b3 & 0xFF);

              i += 4;
              n -= 3;
            }

            ++i;
          } else {
            break;
          }
        } while (true);

        return result.slice(0, length);
      }
    }

    function toBits(callback) {
      return function(data) {
        var bytes = callback(data);

        var bits = bytes.map(function(singleByte) {
          return singleByte.toString(2);
        });

        return bits;
      }
    }

    function decodeBERCompressedIntegers(callback) {
      return function(data) {
        var bytes = callback(data), result = [], buffer = '';

        for (var i = 0; i < bytes.length; i++) {
          var singleByte = bytes[i],
              bits = singleByte.toString(2);

          bits = Array(8 - bits.length + 1).join('0').concat(bits);

          var firstBit = bits[0];
          bits = bits.slice(1, bits.length);

          buffer = buffer.concat(bits);

          if (firstBit === '0') {
            var decoded = parseInt(buffer, 2);
            result.push(decoded);
            buffer = ''
          }
        }

        return result;
      }
    }

    function base64Decode(callback) {
      return function(data, count) {
        var source = callback(data);
        if (count === 0) {
          // m0 is the strict form: four-character groups of the base64
          // alphabet, at most two '=' at the tail, no whitespace, and
          // (like pack.c) no padding over bits a final data character
          // failed to zero out ('+/==' raises, 'MQ==' answers a byte).
          if (!/^([A-Za-z0-9+/]{4})*(([A-Za-z0-9+/]{4}|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==)?)$/.test(source))
            #{::Kernel.raise ::ArgumentError, 'invalid base64'};
          if (source.length > 0 && source.charCodeAt(source.length - 1) === 0x3D) {
            var dual = source.charCodeAt(source.length - 2) === 0x3D,
                lastv = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'.indexOf(source.charAt(source.length - (dual ? 3 : 2)));
            if ((lastv & (dual ? 15 : 3)) !== 0)
              #{::Kernel.raise ::ArgumentError, 'invalid base64'};
          }
        }
        // The raw-form decoder: characters outside the alphabet are
        // ignored, groups pack into bytes left to right and a final 2
        // or 4 bits no byte consumed fall away. One character per byte
        // answers here - the Base64 library's decoders run the bytes
        // through the UTF-8 pre-decode first (stdlib/base64.rb), which
        // is what their UTF-8-sourced specs' byte literals compile to.
        var out = '', acc = 0, bits = 0;
        for (var i = 0; i < source.length; i++) {
          var v = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'.indexOf(source.charAt(i));
          if (v < 0) continue;
          acc = (acc << 6) | v;
          bits += 6;
          if (bits >= 8) {
            bits -= 8;
            out += String.fromCharCode((acc >> bits) & 0xFF);
          }
        }
        return $str(out, 'BINARY');
      }
    }

    // quoted-printable decode
    function qpdecode(callback) {
      return function(data) {
        var string = callback(data);

        return string
          .replace(/[\t\x20]$/gm, '')
          .replace(/=(?:\r\n?|\n|$)/g, '')
          .replace(/=([a-fA-F0-9]{2})/g, function($0, $1) {
            var codePoint = parseInt($1, 16);
            return String.fromCharCode(codePoint);
          });
      }
    }

    function identityFunction(value) { return value; }

    var handlers = {
      // Integer
      'C': identityFunction,
      'S': mapChunksToWords(chunkBy(2, identityFunction)),
      'L': mapChunksToWords(chunkBy(4, identityFunction)),
      'Q': mapChunksToWords(chunkBy(8, identityFunction)),
      'J': null,

      'S>': mapChunksToWords(invertChunks(chunkBy(2, identityFunction))),
      'L>': mapChunksToWords(invertChunks(chunkBy(4, identityFunction))),
      'Q>': mapChunksToWords(invertChunks(chunkBy(8, identityFunction))),

      'I': mapChunksToWords(chunkBy(4, identityFunction)),
      'I>': mapChunksToWords(invertChunks(chunkBy(4, identityFunction))),

      'c': toNByteSigned(1, identityFunction),
      's': toNByteSigned(2, mapChunksToWords(chunkBy(2, identityFunction))),
      'l': toNByteSigned(4, mapChunksToWords(chunkBy(4, identityFunction))),
      'i': toNByteSigned(4, mapChunksToWords(chunkBy(4, identityFunction))),
      'q': mapChunksToWords(chunkBy(8, identityFunction), true),
      'j': null,

      's>': toNByteSigned(2, mapChunksToWords(invertChunks(chunkBy(2, identityFunction)))),
      'l>': toNByteSigned(4, mapChunksToWords(invertChunks(chunkBy(4, identityFunction)))),
      'i>': toNByteSigned(4, mapChunksToWords(invertChunks(chunkBy(4, identityFunction)))),
      'q>': mapChunksToWords(invertChunks(chunkBy(8, identityFunction)), true),

      'n': null, // aliased later
      'N': null, // aliased later
      'v': null, // aliased later
      'V': null, // aliased later

      'U': identityFunction,
      'w': decodeBERCompressedIntegers(identityFunction),
      'x': function(data) { return []; },

      // Float
      'D': mapChunksToFloat(8, hostLittleEndian, identityFunction),
      'd': mapChunksToFloat(8, hostLittleEndian, identityFunction),
      'F': mapChunksToFloat(4, hostLittleEndian, identityFunction),
      'f': mapChunksToFloat(4, hostLittleEndian, identityFunction),
      'E': mapChunksToFloat(8, true, identityFunction),
      'e': mapChunksToFloat(4, true, identityFunction),
      'G': mapChunksToFloat(8, false, identityFunction),
      'g': mapChunksToFloat(4, false, identityFunction),

      // String
      'A': wrapIntoArray(asBinary(joinChars(bytesToAsciiChars(filterTrailingZerosAndSpaces(identityFunction))))),
      'a': wrapIntoArray(asBinary(joinChars(bytesToAsciiChars(identityFunction)))),
      'Z': asBinary(joinChars(bytesToAsciiChars(identityFunction))),
      'B': asAscii(joinChars(identityFunction)),
      'b': asAscii(joinChars(identityFunction)),
      'H': asAscii(joinChars(identityFunction)),
      'h': asAscii(joinChars(identityFunction)),
      'u': asBinary(joinChars(bytesToAsciiChars(uudecode(identityFunction)))),
      'M': asBinary(qpdecode(joinChars(bytesToAsciiChars(identityFunction)))),
      'm': base64Decode(joinChars(bytesToAsciiChars(identityFunction))),

      // LEB128: the chunk reader already decoded the values
      'R': identityFunction,
      'r': identityFunction,

      'P': null,
      'p': null
    };

    function readBytes(n) {
      return function(bytes) {
        var chunk = bytes.slice(0, n);
        bytes = bytes.slice(n, bytes.length);
        return { chunk: chunk, rest: bytes };
      }
    }

    function readUnicodeCharChunk(bytes) {
      if (bytes.length === 0) {
        return { chunk: [], rest: bytes };
      }
      var currentByteIndex = 0;
      var bytesLength = bytes.length;
      function readByte() {
        var result = bytes[currentByteIndex++];
        bytesLength = bytes.length - currentByteIndex;
        return result;
      }

      var c = readByte(), extraLength;

      if (c >> 7 == 0) {
        // 0xxx xxxx
        return { chunk: [c], rest: bytes.slice(currentByteIndex) };
      }

      if (c >> 6 == 0x02) {
        #{::Kernel.raise ::ArgumentError, 'malformed UTF-8 character'}
      }

      if (c >> 5 == 0x06) {
        // 110x xxxx (two bytes)
        extraLength = 1;
      } else if (c >> 4 == 0x0e) {
        // 1110 xxxx (three bytes)
        extraLength = 2;
      } else if (c >> 3 == 0x1e) {
        // 1111 0xxx (four bytes)
        extraLength = 3;
      } else if (c >> 2 == 0x3e) {
        // 1111 10xx (five bytes)
        extraLength = 4;
      } else if (c >> 1 == 0x7e) {
        // 1111 110x (six bytes)
        extraLength = 5;
      } else {
        #{::Kernel.raise 'malformed UTF-8 character'}
      }

      if (extraLength > bytesLength) {
        #{
          expected = `extraLength + 1`
          given = `bytesLength + 1`
          ::Kernel.raise ::ArgumentError, "malformed UTF-8 character (expected #{expected} bytes, given #{given} bytes)"
        }
      }

      // Remove the UTF-8 prefix from the char
      var mask = (1 << (8 - extraLength - 1)) - 1,
          result = c & mask;

      for (var i = 0; i < extraLength; i++) {
        c = readByte();

        if (c >> 6 != 0x02) {
          #{::Kernel.raise 'Invalid multibyte sequence'}
        }

        result = (result << 6) | (c & 0x3f);
      }

      // CRuby answers the codepoint itself: no surrogate splitting, and
      // an exhausted String ends the U directives without padding nils.
      return { chunk: [result], rest: bytes.slice(currentByteIndex) };
    }

    function readUuencodingChunk(buffer) {
      var length = buffer.indexOf(32); // 32 = space

      if (length === -1) {
        return { chunk: buffer, rest: [] };
      } else {
        return { chunk: buffer.slice(0, length), rest: buffer.slice(length, buffer.length) };
      }
    }

    function readNBitsLSBFirst(buffer, count) {
      var result = '';

      while (count > 0 && buffer.length > 0) {
        var singleByte = buffer[0],
            bitsToTake = Math.min(count, 8),
            bytesToTake = Math.ceil(bitsToTake / 8);

        buffer = buffer.slice(1, buffer.length);

        if (singleByte != null) {
          var bits = singleByte.toString(2);
          bits = Array(8 - bits.length + 1).join('0').concat(bits).split('').reverse().join('');

          for (var j = 0; j < bitsToTake; j++) {
            result += bits[j] || '0';
            count--;
          }
        }
      }

      return { chunk: [result], rest: buffer };
    }

    function readNBitsMSBFirst(buffer, count) {
      var result = '';

      while (count > 0 && buffer.length > 0) {
        var singleByte = buffer[0],
            bitsToTake = Math.min(count, 8),
            bytesToTake = Math.ceil(bitsToTake / 8);

        buffer = buffer.slice(1, buffer.length);

        if (singleByte != null) {
          var bits = singleByte.toString(2);
          bits = Array(8 - bits.length + 1).join('0').concat(bits);

          for (var j = 0; j < bitsToTake; j++) {
            result += bits[j] || '0';
            count--;
          }
        }
      }

      return { chunk: [result], rest: buffer };
    }

    function readWhileFirstBitIsOne(buffer) {
      var result = [];

      for (var i = 0; i < buffer.length; i++) {
        var singleByte = buffer[i];

        result.push(singleByte);

        if ((singleByte & 128) === 0) {
          break;
        }
      }

      return { chunk: result, rest: buffer.slice(result.length, buffer.length) };
    }

    // Ruby 4.1's LEB128 family: the chunk reader decodes while it
    // consumes. An incomplete value (continuation byte running out of
    // bytes) answers nil for a fixed count and is skipped with '*'. The
    // digits combine in BigInt and land on a Number at the end, so an
    // oversized decoded value rounds exactly like the spec's oversized
    // Integer literal.
    function readLEB128(buffer, count, signed) {
      var values = [];

      while (buffer.length > 0 && (count === Infinity || values.length < count)) {
        var i, lastDigit = 0, numDigits = 0, value = BigInt(0), done = false;

        for (i = 0; i < buffer.length; i++) {
          var singleByte = buffer[i],
              digit = singleByte & 0x7f;

          value |= BigInt(digit) << BigInt(7 * numDigits);
          lastDigit = digit;
          numDigits++;

          if ((singleByte & 128) === 0) {
            done = true;
            i++;
            break;
          }
        }

        buffer = buffer.slice(i);

        if (!done) {
          if (count !== Infinity) values.push(nil);
          break;
        }

        if (signed && (lastDigit & 0x40) !== 0) value -= BigInt(1) << BigInt(7 * numDigits);
        values.push(Number(value));
      }

      return { chunk: values, rest: buffer };
    }

    // CRuby's Z: a counted Z walks its full width (the value truncates
    // at the first NUL, the cursor does not stop there); Z* consumes up
    // to and including the first NUL, or everything if no NUL appears.
    // (Only the 4.1 '^' directive can see the difference - the value is
    // the same either way.)
    function readTillNullCharacter(buffer, count) {
      var limit = count === Infinity ? buffer.length : Math.min(count, buffer.length),
          result = [],
          consumed = limit;

      for (var i = 0; i < limit; i++) {
        if (buffer[i] === 0) {
          if (count === Infinity) consumed = i + 1;
          break;
        }
        result.push(buffer[i]);
      }

      return { chunk: result, rest: buffer.slice(consumed) };
    }

    function readHexCharsHighNibbleFirst(buffer, count) {
      var result = [];

      while (count > 0 && buffer.length > 0) {
        var singleByte = buffer[0],
            hex = singleByte.toString(16);

        buffer = buffer.slice(1, buffer.length);
        hex = Array(2 - hex.length + 1).join('0').concat(hex);

        if (count === 1) {
          result.push(hex[0]);
          count--;
        } else {
          result.push(hex[0], hex[1]);
          count -= 2;
        }
      }

      return { chunk: result, rest: buffer };
    }

    function readHexCharsLowNibbleFirst(buffer, count) {
      var result = [];

      while (count > 0 && buffer.length > 0) {
        var singleByte = buffer[0],
            hex = singleByte.toString(16);

        buffer = buffer.slice(1, buffer.length);
        hex = Array(2 - hex.length + 1).join('0').concat(hex);

        if (count === 1) {
          result.push(hex[1]);
          count--;
        } else {
          result.push(hex[1], hex[0]);
          count -= 2;
        }
      }

      return { chunk: result, rest: buffer };
    }

    function readNTimesAndMerge(callback) {
      return function(buffer, count) {
        var chunk = [], chunkData, part, i, size;

        if (count === Infinity) {
          while (buffer.length > 0) {
            chunkData = callback(buffer);
            buffer = chunkData.rest;
            part = chunkData.chunk;
            for (i = 0, size = part.length; i < size; i++) chunk[chunk.length] = part[i];
          }
        } else {
          for (i = 0; i < count; i++) {
            chunkData = callback(buffer);
            buffer = chunkData.rest;
            part = chunkData.chunk;
            for (var j = 0, jsize = part.length; j < jsize; j++) chunk[chunk.length] = part[j];
          }
        }

        return { chunk: chunk, rest: buffer };
      }
    }

    function readAll(buffer, count) {
      return { chunk: buffer, rest: [] };
    }

    var readChunk = {
      // Integer
      'C': readNTimesAndMerge(readBytes(1)),
      'S': readNTimesAndMerge(readBytes(2)),
      'L': readNTimesAndMerge(readBytes(4)),
      'Q': readNTimesAndMerge(readBytes(8)),
      'J': null,

      'S>': readNTimesAndMerge(readBytes(2)),
      'L>': readNTimesAndMerge(readBytes(4)),
      'Q>': readNTimesAndMerge(readBytes(8)),

      'I': readNTimesAndMerge(readBytes(4)),
      'I>': readNTimesAndMerge(readBytes(4)),

      'c': readNTimesAndMerge(readBytes(1)),
      's': readNTimesAndMerge(readBytes(2)),
      'l': readNTimesAndMerge(readBytes(4)),
      'i': readNTimesAndMerge(readBytes(4)),
      'q': readNTimesAndMerge(readBytes(8)),
      'j': null,

      's>': readNTimesAndMerge(readBytes(2)),
      'l>': readNTimesAndMerge(readBytes(4)),
      'i>': readNTimesAndMerge(readBytes(4)),
      'q>': readNTimesAndMerge(readBytes(8)),

      'n': null, // aliased later
      'N': null, // aliased later
      'v': null, // aliased later
      'V': null, // aliased later

      'U': readNTimesAndMerge(readUnicodeCharChunk),
      'w': readNTimesAndMerge(readWhileFirstBitIsOne),
      'R': function(buffer, count) { return readLEB128(buffer, count, false); },
      'r': function(buffer, count) { return readLEB128(buffer, count, true); },
      'x': function(buffer, count) {
        if (count === Infinity) count = 1;
        return { chunk: [], rest: buffer.slice(count) };
      },

      // Float
      'D': readNTimesAndMerge(readBytes(8)),
      'd': readNTimesAndMerge(readBytes(8)),
      'F': readNTimesAndMerge(readBytes(4)),
      'f': readNTimesAndMerge(readBytes(4)),
      'E': readNTimesAndMerge(readBytes(8)),
      'e': readNTimesAndMerge(readBytes(4)),
      'G': readNTimesAndMerge(readBytes(8)),
      'g': readNTimesAndMerge(readBytes(4)),

      // String
      'A': readNTimesAndMerge(readBytes(1)),
      'a': readNTimesAndMerge(readBytes(1)),
      'Z': readTillNullCharacter,
      'B': readNBitsMSBFirst,
      'b': readNBitsLSBFirst,
      'H': readHexCharsHighNibbleFirst,
      'h': readHexCharsLowNibbleFirst,
      'u': readNTimesAndMerge(readUuencodingChunk),
      'M': readAll,
      'm': readAll,

      'P': null,
      'p': null
    }

    var autocompletion = {
      // Integer
      'C': true,
      'S': true,
      'L': true,
      'Q': true,
      'J': null,

      'S>': true,
      'L>': true,
      'Q>': true,

      'I': true,
      'I>': true,

      'c': true,
      's': true,
      'l': true,
      'i': true,
      'q': true,
      'j': null,

      's>': true,
      'l>': true,
      'i>': true,
      'q>': true,

      'n': null, // aliased later
      'N': null, // aliased later
      'v': null, // aliased later
      'V': null, // aliased later

      'U': false,
      'w': false,
      'R': true,
      'r': true,
      'x': false,

      // Float
      'D': true,
      'd': true,
      'F': true,
      'f': true,
      'E': true,
      'e': true,
      'G': true,
      'g': true,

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
    }

    var optimized = {
      'C*': handlers['C'],
      'c*': handlers['c'],
      'A*': handlers['A'],
      'a*': handlers['a'],
      'M*': wrapIntoArray(handlers['M']),
      'm*': wrapIntoArray(handlers['m']),
      'S*': handlers['S'],
      's*': handlers['s'],
      'L*': handlers['L'],
      'l*': handlers['l'],
      'Q*': handlers['Q'],
      'q*': handlers['q'],
      'S>*': handlers['S>'],
      's>*': handlers['s>'],
      'L>*': handlers['L>'],
      'l>*': handlers['l>'],
      'Q>*': handlers['Q>'],
      'q>*': handlers['q>'],
      'F*': handlers['F'],
      'f*': handlers['f'],
      'D*': handlers['D'],
      'd*': handlers['d'],
      'E*': handlers['E'],
      'e*': handlers['e'],
      'G*': handlers['G'],
      'g*': handlers['g']
    }

    function alias(existingDirective, newDirective) {
      readChunk[newDirective] = readChunk[existingDirective];
      handlers[newDirective] = handlers[existingDirective];
      autocompletion[newDirective] = autocompletion[existingDirective];
    }

    alias('S>', 'n');
    alias('L>', 'N');

    alias('S', 'v');
    alias('L', 'V');
    alias('D', 'd');
    alias('F', 'f');

    // j/J name the ssize_t/size_t family, 64-bit on this platform (the
    // sizes stdlib/rbconfig/sizeof declares). The parser folds the '!'/_'
    // spellings onto these keys: short/int native markers answer their
    // base width, and the long marker widens l/L onto q/Q.
    alias('q', 'j');
    alias('q>', 'j>');
    alias('Q', 'J');
    alias('Q>', 'J>');
  }

  def unpack(format, offset: 0)
    format = ::Opal.coerce_to!(format, ::String, :to_str)

    # Ruby 4.1: a negative offset counts from the end of the String;
    # before 4.1 any negative offset answered "offset can't be negative".
    if offset < 0
      offset += self.length
      ::Kernel.raise ::ArgumentError, 'offset outside of string' if offset < 0
    end

    %x{
      var output = [];

      // A very optimized handler for U*.
      if (format == "U*" &&
          self.binary_encoding.name === "UTF-8" &&
          typeof self.codePointAt === "function") {

        var cp, j = 0;

        output = new Array(self.length);
        for (var i = offset; i < self.length; i++) {
          cp = output[j++] = self.codePointAt(i);
          if (cp > 0xffff) i++;
        }
        return output.slice(0, j);
      }

      var buffer = self.$bytes(),
          // '@' indexes against the whole String even when an offset was
          // given, so keep the uncut array around for the cursor moves.
          allBytes = buffer;

      #{::Kernel.raise ::ArgumentError, 'offset outside of string' if offset > `buffer`.length}

      if (offset > 0) buffer = buffer.slice(offset);


      // optimization
      var optimizedHandler = optimized[format];
      if (optimizedHandler) {
        return optimizedHandler(buffer);
      }

      function autocomplete(array, size) {
        while (array.length < size) {
          array[array.length] = nil;
        }

        return array;
      }

      function processChunk(directive, count) {
        var chunk,
            chunkReader = readChunk[directive];

        if (chunkReader == null) {
          #{::Kernel.raise "Unsupported unpack directive #{`directive`.inspect} (no chunk reader defined)"}
        }

        var chunkData = chunkReader(buffer, count);
        chunk = chunkData.chunk;
        buffer = chunkData.rest;

        var handler = handlers[directive];

        if (handler == null) {
          #{::Kernel.raise "Unsupported unpack directive #{`directive`.inspect} (no handler defined)"}
        }

        return handler(chunk, count);
      }

      eachDirectiveAndCount(format, 'unpack', function(directive, count, align) {
        // Cursor directives move the read index instead of reading: the
        // position is measured against the whole byte array.
        if (directive === '@') {
          if (count === Infinity && align == null) return; // '@*' has no effect
          var apos = allBytes.length - buffer.length;
          var target = count;
          if (align != null) target = apos % align === 0 ? apos : apos + (align - (apos % align));
          if (target > allBytes.length)
            #{::Kernel.raise ::ArgumentError, '@ outside of string'};
          buffer = allBytes.slice(target);
          return;
        }

        // '^' (Ruby 4.1) answers the current read offset.
        if (directive === '^') {
          output[output.length] = allBytes.length - buffer.length;
          return;
        }

        if (directive === 'X') {
          var pos = allBytes.length - buffer.length,
              back = count === Infinity ? buffer.length : count;
          if (pos < back)
            #{::Kernel.raise ::ArgumentError, 'X outside of string'};
          buffer = allBytes.slice(pos - back);
          return;
        }

        if (directive === 'x') {
          var xskip = allBytes.length - buffer.length;
          if (align != null) {
            // 'x!N' skips forward to the next N-byte boundary
            if (xskip % align !== 0) xskip += align - (xskip % align);
            if (xskip > allBytes.length)
              #{::Kernel.raise ::ArgumentError, 'x outside of string'};
            buffer = allBytes.slice(xskip);
            return;
          }
          if (count === Infinity) {
            buffer = [];
          } else {
            if (xskip + count > allBytes.length)
              #{::Kernel.raise ::ArgumentError, 'x outside of string'};
            buffer = allBytes.slice(xskip + count);
          }
          return;
        }

        var part = processChunk(directive, count);

        if (count !== Infinity) {
          var shouldAutocomplete = autocompletion[directive];

          if (shouldAutocomplete == null) {
            #{::Kernel.raise "Unsupported unpack directive #{`directive`.inspect} (no autocompletion rule defined)"}
          }

          if (shouldAutocomplete) {
            autocomplete(part, count);
          }
        }

        // A handler may return a single value instead of a list of them.
        if (Array.isArray(part)) {
          for (var i = 0, size = part.length; i < size; i++) {
            output[output.length] = part[i];
          }
        } else {
          output[output.length] = part;
        }
      });

      return output;
    }
  end

  def unpack1(format, offset: 0)
    # CRuby's unpack1 runs the whole format (cursor directives move the
    # read index, counts and modifiers are honored) and answers the first
    # decoded value. unpack already carries the optimized C*/U* paths.
    unpack(format, offset: offset)[0]
  end
end
