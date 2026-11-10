# backtick_javascript: true

# This file contains parts of https://github.com/ruby/ruby/blob/master/lib/cgi/util.rb
# licensed under a Ruby license.

class CGI
  module Util
    # URL-encode a string into application/x-www-form-urlencoded.
    # Space characters (+" "+) are encoded with plus signs (+"+"+)
    #   url_encoded_string = CGI.escape("'Stop!' said Fred")
    #      # => "%27Stop%21%27+said+Fred"
    def escape(c)
      %x{
        // Only -._~ and the alphanumerics stay; every other byte becomes an
        // uppercase %XX and a space a +, which is what Ruby does with a gsub
        // over the ASCII-8BIT bytes. encodeURI keeps the reserved characters
        // (`/#&?`) and the non-ASCII ones, so it answered something else.
        let out = "";
        for (const byte of #{c.bytes}) {
          if (byte === 0x20) {
            out += "+";
          } else if ((byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5a) ||
                     (byte >= 0x61 && byte <= 0x7a) || byte === 0x2d || byte === 0x2e ||
                     byte === 0x5f || byte === 0x7e) {
            out += String.fromCharCode(byte);
          } else {
            out += "%" + byte.toString(16).toUpperCase().padStart(2, "0");
          }
        }
        return out;
      }
    end

    # URL-decode an application/x-www-form-urlencoded string with encoding(optional).
    #   string = CGI.unescape("%27Stop%21%27+said+Fred")
    #      # => "'Stop!' said Fred"
    def unescape(c)
      %x{
        // Every %XX pair becomes a byte and a + is a space; decodeURI leaves
        // the escapes that are legal inside a URI (%2F, %3A) alone and hands
        // the input back. The bytes are read as UTF-8 unless the string is
        // binary, which is Ruby's ASCII-8BIT then force_encoding pair.
        const str = String(c);
        const encoder = new TextEncoder();
        const bytes = [];
        for (let i = 0; i < str.length; i++) {
          const ch = str[i];
          if (ch === "+") {
            bytes.push(0x20);
          } else if (ch === "%" && /^[0-9a-fA-F]{2}/.test(str.substr(i + 1, 2))) {
            bytes.push(parseInt(str.substr(i + 1, 2), 16));
            i += 2;
          } else {
            const point = str.codePointAt(i);
            if (point > 0xffff) i++;
            for (const byte of encoder.encode(String.fromCodePoint(point))) bytes.push(byte);
          }
        }
        const bytes_buf = new Uint8Array(bytes);
        const name = (c && c.encoding && c.encoding.name) || "UTF-8";
        if (name === "ASCII-8BIT" || name === "BINARY") {
          // byte-to-char, what Buffer#toString('latin1') answers; TextDecoder's
          // "latin1" is windows-1252 and would move the 0x80-0x9F bytes
          let s = '';
          for (let i = 0; i < bytes_buf.length; i++) s += String.fromCharCode(bytes_buf[i]);
          return Opal.str(s, "BINARY");
        }
        return new TextDecoder("utf-8").decode(bytes_buf);
      }
    end

    # URL-encode a string following RFC 3986
    # Space characters (+" "+) are encoded with (+"%20"+)
    #   url_encoded_string = CGI.escapeURIComponent("'Stop!' said Fred")
    #      # => "%27Stop%21%27%20said%20Fred"
    # Every byte outside the unreserved set (alphanumerics and -._~)
    # becomes an uppercase %XX triplet, multibyte characters and
    # invalid octets included; the result carries the receiver's
    # encoding along for the ride.
    def escapeURIComponent(str)
      str = convert_to_str(str)
      out = ''
      str.bytes.each do |b|
        if (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) ||
           b == 45 || b == 46 || b == 95 || b == 126
          out += b.chr
        else
          out += format('%%%02X', b)
        end
      end
      out.force_encoding(str.encoding)
    end

    # URL-decode a string following RFC 3986 with encoding(optional).
    #   string = CGI.unescapeURIComponent("%27Stop%21%27+said%20Fred")
    #      # => "'Stop!'+said Fred"
    # %XX triplets become the octets they name and every other character
    # is copied as it stands, so a source carrying invalid octets survives
    # the round trip; the result is tagged with the target encoding, CGI's
    # @@accept_charset (UTF-8) when the argument is missing.
    def unescapeURIComponent(str, encoding = nil)
      str = convert_to_str(str)
      if encoding.nil?
        encoding = ::CGI.class_variable_defined?(:@@accept_charset) &&
                   ::CGI.class_variable_get(:@@accept_charset)
        encoding = Encoding::UTF_8 if encoding.nil? || encoding == false
      end
      target = Encoding.find(encoding.is_a?(::Encoding) ? encoding : encoding.to_str)
      %x{
        // Character based scan, like CRuby's unescape_uri: only the %XX
        // triplets are interpreted, every other character of the source
        // travels through untouched.
        const src = str.toString();
        const hexv = function (code) {
          if (code >= 48 && code <= 57) return code - 48;
          if (code >= 65 && code <= 70) return code - 55;
          if (code >= 97 && code <= 102) return code - 87;
          return -1;
        };
        let out = '';
        let i = 0;
        while (i < src.length) {
          if (src.charCodeAt(i) === 37 && i + 2 < src.length) {
            const high = hexv(src.charCodeAt(i + 1)),
                  low = hexv(src.charCodeAt(i + 2));
            if (high >= 0 && low >= 0) {
              out += String.fromCharCode(high * 16 + low);
              i += 3;
              continue;
            }
          }
          out += src[i];
          i += 1;
        }
        if (#{target.name} !== 'UTF-8') return Opal.str(out, #{target});
        // In a UTF-8 String a character up to U+00FF stands for that octet
        // (like CRuby's invalid byte literals) and one above carries its own
        // bytes; when the resulting octets make valid UTF-8, fold them to
        // characters - %CE%B2 becomes "β" - else the octets stay as they are.
        if (!new RegExp('[\\u0080-\\u00ff]').test(out)) return out;
        const octets = [];
        for (const ch of out) {
          const cp = ch.codePointAt(0);
          if (cp <= 0xff) octets.push(cp);
          else octets.push(...new TextEncoder().encode(ch));
        }
        try {
          return new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(octets));
        } catch {
          return out;
        }
      }
    end

    # @private
    def convert_to_str(object)
      return object if object.is_a?(::String)
      if object.respond_to?(:to_str)
        str = object.to_str
        unless str.is_a?(::String)
          ::Kernel.raise ::TypeError,
            "can't convert #{object.class} to String (#{object.class}\#to_str gives #{str.class})"
        end
        return str
      end
      ::Kernel.raise ::TypeError, "no implicit conversion of #{object.nil? ? 'nil' : object.class} into String"
    end

    @@accept_charset = "UTF-8"

    # The set of special characters and their escaped values
    TABLE_FOR_ESCAPE_HTML__ = {
      "'" => '&#39;',
      '&' => '&amp;',
      '"' => '&quot;',
      '<' => '&lt;',
      '>' => '&gt;',
    }

    # Escape special characters in HTML, namely '&\"<>
    #   CGI.escapeHTML('Usage: foo "bar" <baz>')
    #      # => "Usage: foo &quot;bar&quot; &lt;baz&gt;"
    def escapeHTML(string)
      string.gsub(/['&"<>]/, TABLE_FOR_ESCAPE_HTML__)
    end

    # Unescape a string that has been HTML-escaped
    #   CGI.unescapeHTML("Usage: foo &quot;bar&quot; &lt;baz&gt;")
    #      # => "Usage: foo \"bar\" <baz>"
    def unescapeHTML(string)
      string.gsub(/&(apos|amp|quot|gt|lt|\#[0-9]+|\#[xX][0-9A-Fa-f]+);/) do
        match = ::Regexp.last_match(1)
        case match
        when 'apos'                then "'"
        when 'amp'                 then '&'
        when 'quot'                then '"'
        when 'gt'                  then '>'
        when 'lt'                  then '<'
        when /\A#0*(\d+)\z/
          n = ::Regexp.last_match(1).to_i
          n.chr('utf-8')
        when /\A#x([0-9a-f]+)\z/i
          n = ::Regexp.last_match(1).hex
          n.chr('utf-8')
        else
          "&#{match};"
        end
      end
    end

    # Escape only the tags of the specified HTML elements in +string+.
    #
    # Takes an element, elements, or an array of elements. Each element
    # is specified by the name of the element, without angle brackets;
    # that matches both the opening and closing tags, and the attributes
    # inside the opening tag get escaped along with it.
    #
    #   print CGI.escapeElement('<BR><A HREF="url"></A>', "A", "IMG")
    #     # "<BR>&lt;A HREF=&quot;url&quot;&gt;&lt;/A&gt"
    def escapeElement(string, *elements)
      elements = elements[0] if elements[0].is_a?(::Array)
      unless elements.empty?
        # The \b keeps <ARTICLE> out of an "A" request and [^<>]*+ ends
        # the tag at its > or the string end; the whole tag goes through
        # escapeHTML, matching CGI 4.0's cgi/escape.
        string.gsub(%r{</?(?:#{elements.join("|")})\b[^<>]*+>?}im) do |tag|
          escapeHTML(tag)
        end
      else
        string
      end
    end

    # Undo the escaping done by escapeElement for the passed elements.
    #
    #   print CGI.unescapeElement(
    #           CGI.escapeHTML('<BR><A HREF="url"></A>'), "A", "IMG")
    #     # "&lt;BR&gt;<A HREF="url"></A>"
    def unescapeElement(string, *elements)
      elements = elements[0] if elements[0].is_a?(::Array)
      unless elements.empty?
        # The match spans from the &lt; of the element's tag over the
        # entities in its attributes (&(?![gl]t;) keeps the closing
        # &gt; for the tail) to that &gt; or the string end. Upstream
        # writes this repetition atomic with (?>...), which is only a
        # speed-up here: the two alternatives are exclusive on their
        # first character and the tail is optional, so a plain group
        # answers the same - and Node 22's V8 has no atomic groups.
        string.gsub(/&lt;\/?(?:#{elements.join("|")})\b(?:[^&]+|&(?![gl]t;)\w+;)*(?:&gt;)?/im) do |tag|
          unescapeHTML(tag)
        end
      else
        string
      end
    end

    # Synonym for CGI.escapeHTML(str)
    alias escape_html escapeHTML

    # Synonym for CGI.unescapeHTML(str)
    alias unescape_html unescapeHTML

    alias h escapeHTML

    alias escape_element escapeElement

    alias unescape_element unescapeElement
  end

  include Util
  extend Util
end
