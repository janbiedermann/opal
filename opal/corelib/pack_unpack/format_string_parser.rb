# backtick_javascript: true

module ::PackUnpack
  %x{
    var directives = [
      // Integer
      'C',
      'S',
      'L',
      'I',
      'Q',
      'J',

      'c',
      's',
      'l',
      'i',
      'q',
      'j',

      'n',
      'N',
      'v',
      'V',

      'U',
      'w',

      // Float
      'D',
      'd',
      'F',
      'f',
      'E',
      'e',
      'G',
      'g',

      // String
      'A',
      'a',
      'Z',
      'B',
      'b',
      'H',
      'h',
      'u',
      'M',
      'm',

      'P',
      'p',

      // Misc
      '@',
      'X',
      'x'
    ];

    var modifiers = [
      '!', // ignored
      '_', // ignored
      '>', // big endian
      '<'  // little endian
    ];

    self.eachDirectiveAndCount = function(format, kind, callback) {
      var currentDirective,
          currentCount,
          currentModifiers,
          countSpecified,
          starSpecified;

      function reset() {
        currentDirective = null;
        currentCount = 0;
        currentModifiers = [];
        countSpecified = false;
        starSpecified = false;
      }

      reset();

      function yieldAndReset() {
        if (currentDirective == null) {
          reset();
          return;
        }

        var directiveSupportsModifiers = /[sSiIlLqQjJ]/.test(currentDirective);

        if (!directiveSupportsModifiers && currentModifiers.length > 0) {
          #{::Kernel.raise ::ArgumentError, "'#{`currentModifiers[0]`}' allowed only after types sSiIlLqQjJ"}
        }

        // At most one endianness modifier: CRuby answers RangeError for
        // '<>' and for '<<'/'>>' alike.
        var bigEndian = false,
            endiannessCount = 0;

        for (var m = 0; m < currentModifiers.length; m++) {
          if (currentModifiers[m] === '>' || currentModifiers[m] === '<') {
            bigEndian = bigEndian || currentModifiers[m] === '>';
            endiannessCount++;
          }
        }

        if (endiannessCount > 1) {
          #{::Kernel.raise ::RangeError, "Can't use both '<' and '>'"}
        }

        if (!countSpecified) {
          // unpack '@' sits at byte zero unless told otherwise; pack '@'
          // pads to one byte.
          currentCount = kind === 'unpack' && currentDirective === '@' ? 0 : 1;
        }

        // '!' and '_' ask for the native size of the C type: on this
        // platform only the long family differs from the base width
        // (stdlib/rbconfig/sizeof declares long as 64 bit), so the marker
        // widens l/L onto the q/Q keys and is a no-op for the other
        // letters. Endianness composes with it: 'l!>' answers the 64-bit
        // big-endian family (a single '<' needs no key, the engine reads
        // little-endian by default).
        var nativeMarker = currentModifiers.indexOf('!') !== -1 || currentModifiers.indexOf('_') !== -1;
        var directive = currentDirective;

        if (nativeMarker && (directive === 'l' || directive === 'L')) {
          directive = directive === 'l' ? 'q' : 'Q';
        }

        if (bigEndian) {
          directive = directive + '>';
        }

        callback(directive, currentCount);

        reset();
      }

      // The message spells the directive character and shows the whole
      // format inspect-style, so a NUL byte between directives reads
      // "unknown unpack directive '\x00' in 'q\0q'" as in CRuby.
      function escapeForMessage(text) {
        var out = '';

        for (var i = 0; i < text.length; i++) {
          var singleChar = text[i],
              code = text.charCodeAt(i);

          if (singleChar === '\\') out += '\\\\';
          else if (code === 0) out += '\\0';
          else if (code === 9) out += '\\t';
          else if (code === 10) out += '\\n';
          else if (code === 13) out += '\\r';
          else if (code < 0x20 || code === 0x7f) out += '\\x' + code.toString(16).padStart(2, '0');
          else if (singleChar === "'") out += "\\'";
          else out += singleChar;
        }

        return out;
      }

      function messageChar(singleChar) {
        var code = singleChar.charCodeAt(0);
        if (code < 0x20 || code === 0x7f) return '\\x' + code.toString(16).padStart(2, '0');
        return singleChar;
      }

      // CRuby scans the format as it executes it: spaces and '#'-comments
      // sit between the directives, and every other character must *be* a
      // directive (a NUL byte between directives answers "unknown ...
      // directive '\0'", and the message shows the whole format string).
      var i = 0, length = format.length;

      while (i < length) {
        var currentChar = format[i];

        if (currentChar === ' ' || (currentChar >= '\t' && currentChar <= '\r')) {
          i++;
          continue;
        }

        if (currentChar === '#') {
          // a comment runs to the end of its line
          while (i < length && format[i] !== '\n') i++;
          continue;
        }

        if (directives.indexOf(currentChar) === -1) {
          #{::Kernel.raise ::ArgumentError, "unknown #{`kind`} directive '#{`messageChar(currentChar)`}' in '#{`escapeForMessage(format)`}'"}
        }

        reset();
        currentDirective = currentChar;

        // The count and the modifiers follow the directive directly: the
        // modifiers and the '*' count stop being legal once a count is
        // specified, and digits stop at a '*' (CRuby then answers
        // "unknown directive" for the character, as the format parser
        // sees it at a directive position again).
        while (++i < length) {
          var nextChar = format[i];

          if (/\d/.test(nextChar) && starSpecified === false) {
            // Count can be represented as a sequence of digits
            currentCount = currentCount * 10 + parseInt(nextChar, 10);
            countSpecified = true;
          } else if (nextChar === '*' && countSpecified === false) {
            // Count can be represented by a star character
            currentCount = Infinity;
            countSpecified = true;
            starSpecified = true;
          } else if (modifiers.indexOf(nextChar) !== -1 && countSpecified === false) {
            // Directives can be specified only after directive and before count
            currentModifiers.push(nextChar);
          } else {
            break;
          }
        }

        yieldAndReset();
      }
    }
  }
end
