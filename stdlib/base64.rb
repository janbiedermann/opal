# backtick_javascript: true
# helpers: str

# Base64 following CRuby's base64 gem: encode64/decode64 ignore every
# character outside the RFC 4648 alphabet (the padding is even allowed to
# be wrong), strict_encode64/strict_decode64 reject anything not in RFC
# form with ArgumentError 'invalid base64', and the urlsafe_* pair uses
# '-'/'' with optional padding on encoding and auto-padding on decoding.
#
# Answers carry CRuby's encoding tags: US-ASCII for the encoders, BINARY
# for the decoders. Opal strings hold characters and `==` compares
# characters, so a decoder's bytes first pass through a well-formed
# UTF-8 pre-decode - an overlong, surrogate, too-large or broken
# sequence leaves its bytes as single characters - before the BINARY
# label; that is exactly what the parser compiles byte-escape literals
# to. String#unpack("m"/"m0") does NOT route through this file: its
# specs live in binary-encoded source that pins one character per byte,
# so corelib/string/unpack.rb carries its own raw-form copy.
module Base64
  %x{
    var B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var B64_INDEX = (function () {
      var table = new Int8Array(128).fill(-1);
      for (var i = 0; i < 64; i++) table[B64_CHARS.charCodeAt(i)] = i;
      return table;
    })();

    // Strict RFC 4648 form: four-character groups of the alphabet, at
    // most two '=' at the tail, or the empty string.
    function b64StrictForm(str) {
      return /^([A-Za-z0-9+/]{4})*(([A-Za-z0-9+/]{4}|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==)?)$/.test(str);
    }

    // CRuby's m0 (pack.c) also rejects non-canonical padding: the bits
    // of the final data character that no output byte consumed must be
    // zero ('+/==' raises, 'MQ==' answers a byte).
    function b64StrictCanonical(str) {
      if (str.length === 0) return true;
      if (str.charCodeAt(str.length - 1) !== 0x3D) return true;
      var last = B64_INDEX[str.charCodeAt(str.length - (str.charCodeAt(str.length - 2) === 0x3D ? 3 : 2))];
      return (last & (str.charCodeAt(str.length - 2) === 0x3D ? 15 : 3)) === 0;
    }

    function b64Encode(str) {
      var out = '', i = 0, n = str.length;
      while (i < n) {
        var c1 = str.charCodeAt(i++),
            has2 = i < n, c2 = has2 ? str.charCodeAt(i++) : 0,
            has3 = i < n, c3 = has3 ? str.charCodeAt(i++) : 0;
        if (c1 > 0xFF || (has2 && c2 > 0xFF) || (has3 && c3 > 0xFF))
          #{::Kernel.raise ::ArgumentError, 'invalid character (failed: The string to be encoded contains characters outside of the Latin1 range.)'};
        var bits = (c1 << 16) | (c2 << 8) | c3;
        out += B64_CHARS.charAt((bits >> 18) & 63) + B64_CHARS.charAt((bits >> 12) & 63) +
          (has2 ? B64_CHARS.charAt((bits >> 6) & 63) : '=') +
          (has3 ? B64_CHARS.charAt(bits & 63) : '=');
      }
      return out;
    }

    // Lenient alphabet scan: characters outside it (newlines, wrong
    // padding, junk) are ignored, groups pack left to right and the
    // final 2 or 4 bits that no byte consumed fall away.
    function b64DecodeBytes(str) {
      var bytes = [], acc = 0, bits = 0;
      for (var i = 0; i < str.length; i++) {
        var code = str.charCodeAt(i);
        var v = code < 128 ? B64_INDEX[code] : -1;
        if (v < 0) continue;
        acc = (acc << 6) | v;
        bits += 6;
        if (bits >= 8) {
          bits -= 8;
          bytes.push((acc >> bits) & 0xFF);
        }
      }
      return bytes;
    }

    // Bytes to characters through well-formed UTF-8 only: overlong
    // leads (C0/C1, E0 80-9F, F0 80-8F), surrogates (ED A0-BF) and
    // sequences past U+10FFFF (F4 90-) fall back to the lead byte as a
    // single character, exactly like the parser's decoding of
    // hex-escape literals.
    function utf8BytesToChars(bytes) {
      var out = '', i = 0, n = bytes.length;
      while (i < n) {
        var b = bytes[i], cp;
        if (b < 0x80) { cp = b; i++; }
        else if (b >= 0xC2 && b <= 0xDF && i + 1 < n && (bytes[i + 1] & 0xC0) === 0x80) {
          cp = ((b & 0x1F) << 6) | (bytes[i + 1] & 0x3F);
          i += 2;
        }
        else if (b >= 0xE0 && b <= 0xEF && i + 2 < n &&
            (bytes[i + 1] & 0xC0) === 0x80 && (bytes[i + 2] & 0xC0) === 0x80 &&
            !(b === 0xE0 && bytes[i + 1] <= 0x9F) && !(b === 0xED && bytes[i + 1] >= 0xA0)) {
          cp = ((b & 0x0F) << 12) | ((bytes[i + 1] & 0x3F) << 6) | (bytes[i + 2] & 0x3F);
          i += 3;
        }
        else if (b >= 0xF0 && b <= 0xF4 && i + 3 < n &&
            (bytes[i + 1] & 0xC0) === 0x80 && (bytes[i + 2] & 0xC0) === 0x80 && (bytes[i + 3] & 0xC0) === 0x80 &&
            !(b === 0xF0 && bytes[i + 1] <= 0x8F) && !(b === 0xF4 && bytes[i + 1] >= 0x90)) {
          cp = ((b & 0x07) << 18) | ((bytes[i + 1] & 0x3F) << 12) | ((bytes[i + 2] & 0x3F) << 6) | (bytes[i + 3] & 0x3F);
          i += 4;
        }
        else { cp = b; i++; }
        out += String.fromCodePoint(cp);
      }
      return out;
    }
  }

  def self.decode64(string)
    `return $str(utf8BytesToChars(b64DecodeBytes(string)), 'BINARY')`
  end

  def self.encode64(string)
    `return $str(b64Encode(string).replace(/(.{60})/g, "$1\n").replace(/([^\n])$/g, "$1\n"), 'US-ASCII')`
  end

  def self.strict_decode64(string)
    `if (!b64StrictForm(string) || !b64StrictCanonical(string))
      #{::Kernel.raise ::ArgumentError, 'invalid base64'}`
    `return $str(utf8BytesToChars(b64DecodeBytes(string)), 'BINARY')`
  end

  def self.strict_encode64(string)
    `return $str(b64Encode(string), 'US-ASCII')`
  end

  def self.urlsafe_decode64(string)
    # the gem's auto-padding: a missing tail pad is added when the
    # string neither ends in '=' nor already fills a four-group
    string = string.ljust((string.length + 3) & ~3, '=') if !string.end_with?('=') && string.length % 4 != 0
    strict_decode64(string.tr('-_', '+/'))
  end

  def self.urlsafe_encode64(string, padding: true)
    str = strict_encode64(string)
    str = str.chomp('==').chomp('=') unless padding
    `$str(#{str.tr('+/', '-_')}, 'US-ASCII')`
  end
end
