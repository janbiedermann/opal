# NOTE: run npm run format-filters after changing this file
opal_filter "Encoding" do
  fails "Encoding#dummy? returns true for dummy encodings" # Expected false to be true
  fails "Encoding#replicate can be associated with a String" # NoMethodError: undefined method `replicate' for #<Encoding:US-ASCII>
  fails "Encoding#replicate returns a replica of ASCII" # NoMethodError: undefined method `replicate' for #<Encoding:US-ASCII>
  fails "Encoding#replicate returns a replica of ISO-2022-JP" # NoMethodError: undefined method `replicate' for #<Encoding:ISO-2022-JP>
  fails "Encoding#replicate returns a replica of UTF-16BE" # NoMethodError: undefined method `replicate' for #<Encoding:UTF-16BE>
  fails "Encoding#replicate returns a replica of UTF-8" # NoMethodError: undefined method `replicate' for #<Encoding:UTF-8>
  fails "Encoding#replicate warns about deprecation" # NoMethodError: undefined method `replicate' for #<Encoding:US-ASCII>
  fails "Encoding.aliases has a 'locale' key and its value equals the name of the encoding found by the locale charmap" # Exception: name.toUpperCase is not a function
  fails "Encoding.compatible? Regexp, Symbol returns US-ASCII if both are US-ASCII" # Expected nil == #<Encoding:US-ASCII> to be truthy but was false
  fails "Encoding.compatible? Symbol, Regexp returns US-ASCII if both are US-ASCII" # Expected nil == #<Encoding:US-ASCII> to be truthy but was false
  fails "Encoding.compatible? Symbol, Symbol returns US-ASCII if both are US-ASCII" # Expected nil == #<Encoding:US-ASCII> to be truthy but was false
  fails "Encoding.compatible? Symbol, Symbol returns the first's Encoding if it is not ASCII only" # Expected #<Encoding:ASCII-8BIT> to be computed by Encoding.compatible? from "ÿ", "abc" (computed nil instead)
  fails "Encoding.find raises a TypeError if passed a Symbol" # Expected TypeError but no exception was raised (#<Encoding:UTF-8> was returned)
  fails "Encoding.list includes CESU-8 encoding" # NameError: uninitialized constant Encoding::CESU_8
  fails "Encoding.locale_charmap returns a String" # Expected nil (NilClass) to be an instance of String
  fails "Encoding.locale_charmap returns a value based on the LC_ALL environment variable" # NotImplementedError: NotImplementedError
  fails "Hash literal does not change encoding of literal string keys during creation" # Expected #<Encoding:UTF-8> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "Integer#to_s bignum returns a String in US-ASCII encoding when Encoding.default_internal is nil" # NoMethodError: undefined method `default_internal' for Encoding
  fails "Integer#to_s bignum returns a String in US-ASCII encoding when Encoding.default_internal is not nil" # NoMethodError: undefined method `default_internal' for Encoding
  fails "Integer#to_s bignum when given no base returns self converted to a String using base 10" # NoMethodError: undefined method `default_internal' for Encoding
  fails "Integer#to_s fixnum returns a String in US-ASCII encoding when Encoding.default_internal is nil" # NoMethodError: undefined method `default_internal' for Encoding
  fails "Integer#to_s fixnum returns a String in US-ASCII encoding when Encoding.default_internal is not nil" # NoMethodError: undefined method `default_internal' for Encoding
  fails "Marshal.dump when passed an IO calls binmode when it's defined" # ArgumentError: [Marshal.dump] wrong number of arguments (given 2, expected 1)
  fails "Marshal.dump with a String dumps a String in another encoding" # Expected "\x04\b\"\x0Fm\x00ö\x00h\x00r\x00e\x00" == "\x04\bI\"\x0Fm\x00ö\x00h\x00r\x00e\x00\x06:\rencoding\"\rUTF-16LE" to be truthy but was false
  fails "Marshal.dump with a String dumps a US-ASCII String" # Expected "\x04\b\"\babc" == "\x04\bI\"\babc\x06:\x06EF" to be truthy but was false
  fails "Marshal.dump with a String dumps a UTF-8 String" # Expected "\x04\b\"\vmÃ¶hre" == "\x04\bI\"\vmÃ¶hre\x06:\x06ET" to be truthy but was false
  fails "Marshal.dump with a String dumps multiple strings using symlinks for the :E (encoding) symbol" # Expected "\x04\b[\a\"\x00@\x06" == "\x04\b[\aI\"\x00\x06:\x06EFI\"\x00\x06;\x00T" to be truthy but was false
  fails "Marshal.load for a String loads a String in another encoding" # NameError: 'encoding' is not allowed as an instance variable name
  fails "Marshal.load for a String loads a US-ASCII String" # Expected #<Encoding:UTF-8> to be identical to #<Encoding:US-ASCII>
  fails "MatchData#post_match sets an empty result to the encoding of the source String" # Expected #<Encoding:UTF-8> to be identical to #<Encoding:ISO-8859-1>
  fails "MatchData#post_match sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "MatchData#pre_match sets an empty result to the encoding of the source String" # Expected #<Encoding:UTF-8> to be identical to #<Encoding:ISO-8859-1>
  fails "MatchData#pre_match sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "Predefined global $& sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "Predefined global $' sets an empty result to the encoding of the source String" # Expected #<Encoding:UTF-8> to be identical to #<Encoding:ISO-8859-1>
  fails "Predefined global $' sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "Predefined global $+ sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "Predefined global $` sets an empty result to the encoding of the source String" # Expected #<Encoding:UTF-8> to be identical to #<Encoding:ISO-8859-1>
  fails "Predefined global $` sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "Predefined globals $1..N sets the encoding to the encoding of the source String" # NameError: uninitialized constant Encoding::EUC_JP
  fails "Regexp#match with [string, position] when given a negative position raises an ArgumentError for an invalid encoding" # Expected ArgumentError but no exception was raised (nil was returned)
  fails "Regexp#match with [string, position] when given a positive position raises an ArgumentError for an invalid encoding" # Expected ArgumentError but no exception was raised (#<MatchData "ell" 1:"e" 2:"l"> was returned)
  fails "Ruby String interpolation raises an Encoding::CompatibilityError if the Encodings are not compatible" # Expected CompatibilityError but no exception was raised ("あ ÿ" was returned)
  fails "Source files encoded in UTF-16 BE with a BOM are invalid because they contain an invalid UTF-8 sequence before the encoding comment" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x49e4c>
  fails "Source files encoded in UTF-16 LE with a BOM are invalid because they contain an invalid UTF-8 sequence before the encoding comment" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x49e4c>
  fails "Source files encoded in UTF-16 LE without a BOM are parsed as empty because they contain a NUL byte before the encoding comment" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x9a8a0>
  fails "String#* raises an ArgumentError if the length of the resulting string doesn't fit into a long" # Expected ArgumentError but got: RangeError (multiply count must not overflow maximum string size)
  fails "String#[]= with String index encodes the String in an encoding compatible with the replacement" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with String index raises an Encoding::CompatibilityError if the replacement encoding is incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#[]= with String index replaces characters with a multibyte character" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with String index replaces multibyte characters with characters" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with String index replaces multibyte characters with multibyte characters" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index deletes a multibyte character" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index encodes the String in an encoding compatible with the replacement" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index inserts a multibyte character" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index raises an Encoding::CompatibilityError if the replacement encoding is incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#[]= with a Range index replaces characters with a multibyte character" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index replaces multibyte characters by negative indexes" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index replaces multibyte characters with characters" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Range index replaces multibyte characters with multibyte characters" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Regexp index encodes the String in an encoding compatible with the replacement" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Regexp index raises an Encoding::CompatibilityError if the replacement encoding is incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#[]= with a Regexp index replaces characters with a multibyte character" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Regexp index replaces multibyte characters with characters" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#[]= with a Regexp index replaces multibyte characters with multibyte characters" # NotImplementedError: String#[]= not supported. Mutable String methods are not supported in Opal.
  fails "String#ascii_only? returns false after appending non ASCII characters to an empty String" # NotImplementedError: String#<< not supported. Mutable String methods are not supported in Opal.
  fails "String#ascii_only? returns false when concatenating an ASCII and non-ASCII String" # NoMethodError: undefined method `concat' for ""
  fails "String#ascii_only? returns false when replacing an ASCII String with a non-ASCII String" # NoMethodError: undefined method `replace' for ""
  fails "String#b returns new string without modifying self" # Expected "こんちには" not to be identical to "こんちには"
  fails "String#byteslice on on non ASCII strings returns byteslice of unicode strings" # Expected nil == "\x81" to be truthy but was false
  fails "String#center with length, padding with width, pattern raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#center with length, padding with width, pattern returns a String in the compatible encoding" # NameError: uninitialized constant Encoding::IBM437
  fails "String#chars returns a different character if the String is transcoded" # ArgumentError: unknown encoding name - iso-8859-15
  fails "String#chars uses the String's encoding to determine what characters it contains" # Expected ["�"] == ["𤭢"] to be truthy but was false
  fails "String#chr returns a copy of self" # Expected "e" not to be identical to "e"
  fails "String#codepoints round-trips to the original String using Integer#chr" # NotImplementedError: String#<< not supported. Mutable String methods are not supported in Opal.
  fails "String#each_char returns a different character if the String is transcoded" # ArgumentError: unknown encoding name - iso-8859-15
  fails "String#each_char uses the String's encoding to determine what characters it contains" # Expected ["�"] == ["𤭢"] to be truthy but was false
  fails "String#each_codepoint round-trips to the original String using Integer#chr" # NotImplementedError: String#<< not supported. Mutable String methods are not supported in Opal.
  fails "String#encode when passed no options raises an Encoding::ConverterNotFoundError when no conversion is possible" # NameError: uninitialized constant Encoding::Emacs_Mule
  fails "String#encode when passed no options returns a copy for a ASCII-only String when Encoding.default_internal is nil" # Expected "abc".equal? "abc" to be falsy but was true
  fails "String#encode when passed no options returns a copy when Encoding.default_internal is nil" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encode when passed no options transcodes a 7-bit String despite no generic converting being available" # Expected Encoding::ConverterNotFoundError but got: NameError
  fails "String#encode when passed no options transcodes to Encoding.default_internal when set" # Expected "¤¢" == "あ" to be truthy but was false
  fails "String#encode when passed options raises an Encoding::ConverterNotFoundError when no conversion is possible despite 'invalid: :replace, undef: :replace'" # NameError: uninitialized constant Encoding::Emacs_Mule
  fails "String#encode when passed options replace multiple invalid bytes at the end with a single replacement character" # Expected "こã\u0081" == "こ\uFFFD" to be truthy but was false
  fails "String#encode when passed options replaces invalid characters when replacing Emacs-Mule encoded strings" # ArgumentError: unknown encoding name - Emacs-Mule
  fails "String#encode when passed options replaces invalid encoding in source using a specified replacement even when a fallback is given" # Expected "\u3061\u00E3\u0081\u00FF" == "\u3061foofoo" to be truthy but was false
  fails "String#encode when passed options replaces invalid encoding in source using replace even when fallback is given as proc" # Expected "\u3061\u00E3\u0081\u00FF" == "\u3061foofoo" to be truthy but was false
  fails "String#encode when passed options replaces invalid encoding in source with a specified replacement" # Expected "\u3061\u00E3\u0081\u00FF" == "\u3061foofoo" to be truthy but was false
  fails "String#encode when passed options replaces invalid encoding in source with default replacement" # Expected "\u3061\u00E3\u0081\u00FF" == "\u3061\uFFFD\uFFFD" to be truthy but was false
  fails "String#encode when passed options returns a copy when Encoding.default_internal is nil" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encode when passed options transcodes to Encoding.default_internal when set" # Expected "¤¢" == "あ" to be truthy but was false
  fails "String#encode when passed to encoding accepts a String argument" # Expected "¤¢" == "あ" to be truthy but was false
  fails "String#encode when passed to encoding calls #to_str to convert the object to an Encoding" # Expected "¤¢" == "あ" to be truthy but was false
  fails "String#encode when passed to encoding raises an Encoding::ConverterNotFoundError when no conversion is possible" # Expected Encoding::ConverterNotFoundError but got: NameError
  fails "String#encode when passed to encoding returns a copy when passed the same encoding as the String" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encode when passed to encoding transcodes Japanese multibyte characters" # Expected "あいうえお" == "\e$B$\"$$$&$($*\e(B" to be truthy but was false
  fails "String#encode when passed to encoding transcodes a 7-bit String despite no generic converting being available" # Expected Encoding::ConverterNotFoundError but got: NameError
  fails "String#encode when passed to encoding transcodes to the passed encoding" # Expected "¤¢" == "あ" to be truthy but was false
  fails "String#encode when passed to, from calls #to_str to convert the from object to an Encoding" # Expected "\x{A4A2}" == "\xA6\xD0\x8F\xAB\xE4\x8F\xAB\xB1" to be truthy but was false
  fails "String#encode when passed to, from returns a copy in the destination encoding when both encodings are the same" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encode when passed to, from returns the transcoded string" # Expected "\u0000\u0000\u0000\u001F" == "\u0000\u001F" to be truthy but was false
  fails "String#encode when passed to, from transcodes between the encodings ignoring the String encoding" # Expected "\x{A4A2}" == "\xA6\xD0\x8F\xAB\xE4\x8F\xAB\xB1" to be truthy but was false
  fails "String#encode when passed to, from, options calls #to_hash to convert the options object" # Expected "ab\xFFc" == "ab?c" to be truthy but was false
  fails "String#encode when passed to, from, options calls #to_str to convert the from object to an encoding" # Expected "ab\xFFc" == "ab?c" to be truthy but was false
  fails "String#encode when passed to, from, options calls #to_str to convert the to object to an encoding" # Expected "ab\xFFc" == "ab?c" to be truthy but was false
  fails "String#encode when passed to, from, options replaces invalid characters in the destination encoding" # Expected "ab\xFFc" == "ab?c" to be truthy but was false
  fails "String#encode when passed to, from, options replaces undefined characters in the destination encoding" # Expected "\x{A4A2}?\x{A4A2}" == "\xA4\xA2?\xA4\xA2" to be truthy but was false
  fails "String#encode when passed to, from, options returns a copy in the destination encoding when both encodings are the same" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encode when passed to, from, options returns a copy when both encodings are the same" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encode when passed to, options calls #to_hash to convert the options object" # Expected "\x{A4A2}?\x{A4A2}" == "\xA4\xA2?\xA4\xA2" to be truthy but was false
  fails "String#encode when passed to, options replaces invalid characters in the destination encoding" # Expected "ab\xFFc" == "ab?c" to be truthy but was false
  fails "String#encode when passed to, options replaces undefined characters in the destination encoding" # Expected "\x{A4A2}?\x{A4A2}" == "\xA4\xA2?\xA4\xA2" to be truthy but was false
  fails "String#encode when passed to, options returns a copy when the destination encoding is the same as the String encoding" # Expected "あ".equal? "あ" to be falsy but was true
  fails "String#encoding for Strings with \\u escapes returns the given encoding if #encode!has been called" # NameError: uninitialized constant Encoding::SHIFT_JIS
  fails "String#encoding for Strings with \\x escapes returns the given encoding if #encode!has been called" # NameError: uninitialized constant Encoding::SHIFT_JIS
  fails "String#encoding for Strings with \\x escapes returns the given encoding if #force_encoding has been called" # NameError: uninitialized constant Encoding::SHIFT_JIS
  fails "String#encoding for Strings with \\x escapes returns the source encoding when an escape creates a byte with the 8th bit set if the source encoding isn't US-ASCII" # NameError: uninitialized constant Encoding::ISO8859_9
  fails "String#encoding returns the given encoding if #encode!has been called" # NameError: uninitialized constant Encoding::SHIFT_JIS
  fails "String#force_encoding does not transcode self" # Expected "é" == "é" to be falsy but was true
  fails "String#force_encoding sets the encoding even if the String contents are invalid in that encoding" # ArgumentError: unknown encoding name - euc-jp
  fails "String#index with Regexp raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#index with String raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#insert with index, other inserts a character into a multibyte encoded string" # NoMethodError: undefined method `insert' for "ありがとう"
  fails "String#insert with index, other raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#insert with index, other returns a String in the compatible encoding" # NoMethodError: undefined method `insert' for ""
  fails "String#length returns the length of the new self after encoding is changed" # Expected 4 == 12 to be truthy but was false
  fails "String#ljust with length, padding with width, pattern raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#ord raises an ArgumentError if called on an empty String" # Exception: Cannot read properties of undefined (reading '$pretty_inspect')
  fails "String#rindex with Regexp raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#rjust with length, padding with width, pattern raises an Encoding::CompatibilityError if the encodings are incompatible" # NameError: uninitialized constant Encoding::EUC_JP
  fails "String#size returns the length of the new self after encoding is changed" # Expected 4 == 12 to be truthy but was false
  fails "String#valid_encoding? returns false if a valid String had an invalid character appended to it" # NotImplementedError: String#<< not supported. Mutable String methods are not supported in Opal.
  fails "String#valid_encoding? returns true for all encodings self is valid in" # Expected true to be false
  fails "String#valid_encoding? returns true if an invalid string is appended another invalid one but both make a valid string" # Expected true to be false
  fails "The predefined global constant ARGV contains Strings encoded in locale Encoding" # NotImplementedError: NotImplementedError
  fails "The predefined global constant STDERR has the encodings set by #set_encoding" # NotImplementedError: NotImplementedError
  fails "The predefined global constant STDIN has the encodings set by #set_encoding" # NotImplementedError: NotImplementedError
  fails "The predefined global constant STDIN retains the encoding set by #set_encoding when Encoding.default_external is changed" # NotImplementedError: NotImplementedError
  fails "The predefined global constant STDOUT has nil for the external encoding despite Encoding.default_external being changed" # Expected #<Encoding:ASCII-8BIT> to be nil
  fails "The predefined global constant STDOUT has nil for the external encoding" # Expected #<Encoding:ASCII-8BIT> to be nil
  fails "The predefined global constant STDOUT has the encodings set by #set_encoding" # NotImplementedError: NotImplementedError
end
