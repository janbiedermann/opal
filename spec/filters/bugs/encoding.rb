# NOTE: run npm run format-filters after changing this file
opal_filter "Encoding" do
  fails "Encoding.compatible? Regexp, Symbol returns US-ASCII if both are US-ASCII" # Symbol is String: the literal keeps the UTF-8 file tag, compatible? answers UTF-8 where CRuby answers US-ASCII
  fails "Encoding.compatible? Symbol, Regexp returns US-ASCII if both are US-ASCII" # Symbol is String: the literal keeps the UTF-8 file tag, compatible? answers UTF-8 where CRuby answers US-ASCII
  fails "Encoding.compatible? Symbol, Symbol returns US-ASCII if both are US-ASCII" # Symbol is String: the literal keeps the UTF-8 file tag, compatible? answers UTF-8 where CRuby answers US-ASCII
  fails "Encoding.compatible? Symbol, Symbol returns the first's Encoding if it is not ASCII only" # the "ÿ" literal decodes to one character: the BINARY answer CRuby derives from its byte content needs the byte model
  fails "Encoding.find raises a TypeError if passed a Symbol" # Symbol is String: find resolves it instead of raising TypeError
  fails "Hash literal does not change encoding of literal string keys during creation" # literal hash keys keep the UTF-8 tag: the BINARY spelling of a byte-tagged source file is the parser's byte model
  fails "Integer#to_s bignum when given no base returns self converted to a String using base 10" # a bignum literal past 2**53 is a JS double: to_s renders the rounded value
  fails "Marshal.dump with a String ignores overridden name method when dumps a String subclass" # CRuby's String.new answers an ASCII-8BIT tagged empty String (so no encoding ivar); Opal tags it UTF-8, adding the I...ET section
  fails "MatchData#post_match sets an empty result to the encoding of the source String" # MatchData answers carry the source String's tag through the match machinery, which does not propagate the receiver's tag yet
  fails "MatchData#post_match sets the encoding to the encoding of the source String" # MatchData answers carry the source String's tag through the match machinery, which does not propagate the receiver's tag yet
  fails "MatchData#pre_match sets an empty result to the encoding of the source String" # MatchData answers carry the source String's tag through the match machinery, which does not propagate the receiver's tag yet
  fails "MatchData#pre_match sets the encoding to the encoding of the source String" # MatchData answers carry the source String's tag through the match machinery, which does not propagate the receiver's tag yet
  fails "Predefined global $& sets the encoding to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Predefined global $' sets an empty result to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Predefined global $' sets the encoding to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Predefined global $+ sets the encoding to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Predefined global $` sets an empty result to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Predefined global $` sets the encoding to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Predefined globals $1..N sets the encoding to the encoding of the source String" # the global reads the match machinery, which does not propagate the source String's tag yet
  fails "Regexp#match with [string, position] when given a negative position raises an ArgumentError for an invalid encoding" # the invalid-encoding ArgumentError for a character position needs CRuby's byte indexing
  fails "Regexp#match with [string, position] when given a positive position raises an ArgumentError for an invalid encoding" # the invalid-encoding ArgumentError for a character position needs CRuby's byte indexing
  fails "Ruby String interpolation raises an Encoding::CompatibilityError if the Encodings are not compatible" # interpolation concatenates tagged characters without raising on incompatible tags
  fails "Source files encoded in UTF-16 BE with a BOM are invalid because they contain an invalid UTF-8 sequence before the encoding comment" # the loader parses the script instead of rejecting the invalid UTF-8 bytes with 'invalid multibyte char'
  fails "Source files encoded in UTF-16 LE with a BOM are invalid because they contain an invalid UTF-8 sequence before the encoding comment" # the loader parses the script instead of rejecting the invalid UTF-8 bytes with 'invalid multibyte char'
  fails "String#[]= with String index encodes the String in an encoding compatible with the replacement" # String#[]= is an unsupported mutable String method
  fails "String#[]= with String index raises an Encoding::CompatibilityError if the replacement encoding is incompatible" # String#[]= is an unsupported mutable String method
  fails "String#[]= with String index replaces characters with a multibyte character" # String#[]= is an unsupported mutable String method
  fails "String#[]= with String index replaces multibyte characters with characters" # String#[]= is an unsupported mutable String method
  fails "String#[]= with String index replaces multibyte characters with multibyte characters" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index deletes a multibyte character" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index encodes the String in an encoding compatible with the replacement" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index inserts a multibyte character" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index raises an Encoding::CompatibilityError if the replacement encoding is incompatible" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index replaces characters with a multibyte character" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index replaces multibyte characters by negative indexes" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index replaces multibyte characters with characters" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Range index replaces multibyte characters with multibyte characters" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Regexp index encodes the String in an encoding compatible with the replacement" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Regexp index raises an Encoding::CompatibilityError if the replacement encoding is incompatible" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Regexp index replaces characters with a multibyte character" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Regexp index replaces multibyte characters with characters" # String#[]= is an unsupported mutable String method
  fails "String#[]= with a Regexp index replaces multibyte characters with multibyte characters" # String#[]= is an unsupported mutable String method
  fails "String#ascii_only? returns false when replacing an ASCII String with a non-ASCII String" # String#replace is an unsupported mutable String method
  fails "String#b returns new string without modifying self" # String#b answers the primitive itself: primitives have no per-object copy to differ from self
  fails "String#center with length, padding with width, pattern raises an Encoding::CompatibilityError if the encodings are incompatible" # padding concatenates tagged strings without raising on incompatible tags
  fails "String#center with length, padding with width, pattern returns a String in the compatible encoding"
  fails "String#chars returns a different character if the String is transcoded" # segmenting a byte-tagged String needs the codec tables CRuby's encodings carry
  fails "String#chars uses the String's encoding to determine what characters it contains" # segmenting a byte-tagged String needs the codec tables CRuby's encodings carry
  fails "String#chr returns a copy of self" # String#chr answers the primitive itself: primitives have no per-object copy to differ from self
  fails "String#codepoints round-trips to the original String using Integer#chr" # the binary-tagged accumulator meets the chr(Encoding::UTF_8) answer in <<: CRuby's compatible? promotion, Opal's box << raises CompatibilityError
  fails "String#each_char returns a different character if the String is transcoded" # segmenting a byte-tagged String needs the codec tables CRuby's encodings carry
  fails "String#each_char uses the String's encoding to determine what characters it contains" # segmenting a byte-tagged String needs the codec tables CRuby's encodings carry
  fails "String#each_codepoint round-trips to the original String using Integer#chr" # the binary-tagged accumulator meets the chr(Encoding::UTF_8) answer in <<: CRuby's compatible? promotion, Opal's box << raises CompatibilityError # the padded result keeps the receiver's tag instead of the Encoding.compatible? result
  fails "String#encode when passed no options returns a copy for a ASCII-only String when Encoding.default_internal is nil" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed no options returns a copy when Encoding.default_internal is nil" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed no options transcodes to Encoding.default_internal when set" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed options replace multiple invalid bytes at the end with a single replacement character" # invalid/undefined byte-level replacement needs the codec tables and the byte stream
  fails "String#encode when passed options replaces invalid characters when replacing Emacs-Mule encoded strings" # invalid/undefined byte-level replacement needs the codec tables and the byte stream
  fails "String#encode when passed options replaces invalid encoding in source using a specified replacement even when a fallback is given" # invalid/undefined byte-level replacement needs the codec tables and the byte stream
  fails "String#encode when passed options replaces invalid encoding in source using replace even when fallback is given as proc" # invalid/undefined byte-level replacement needs the codec tables and the byte stream
  fails "String#encode when passed options replaces invalid encoding in source with a specified replacement" # invalid/undefined byte-level replacement needs the codec tables and the byte stream
  fails "String#encode when passed options replaces invalid encoding in source with default replacement" # invalid/undefined byte-level replacement needs the codec tables and the byte stream
  fails "String#encode when passed options returns a copy when Encoding.default_internal is nil" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed options transcodes to Encoding.default_internal when set" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to encoding accepts a String argument" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to encoding calls #to_str to convert the object to an Encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to encoding returns a copy when passed the same encoding as the String" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed to encoding transcodes Japanese multibyte characters" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to encoding transcodes to the passed encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from calls #to_str to convert the from object to an Encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from returns a copy in the destination encoding when both encodings are the same" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed to, from returns the transcoded string" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from transcodes between the encodings ignoring the String encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from, options calls #to_hash to convert the options object" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from, options calls #to_str to convert the from object to an encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from, options calls #to_str to convert the to object to an encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from, options replaces invalid characters in the destination encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from, options replaces undefined characters in the destination encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, from, options returns a copy in the destination encoding when both encodings are the same" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed to, from, options returns a copy when both encodings are the same" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encode when passed to, options calls #to_hash to convert the options object" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, options replaces invalid characters in the destination encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, options replaces undefined characters in the destination encoding" # an actual transcode to EUC-JP bytes is out of the character model's reach
  fails "String#encode when passed to, options returns a copy when the destination encoding is the same as the String encoding" # String#encode answers the primitive unchanged: primitives have no per-object copy to differ from self
  fails "String#encoding for Strings with \\u escapes returns the given encoding if #encode!has been called" # String#encode! is an unsupported mutable String method
  fails "String#encoding for Strings with \\x escapes returns the given encoding if #encode!has been called" # String#encode! is an unsupported mutable String method
  fails "String#encoding for Strings with \\x escapes returns the source encoding when an escape creates a byte with the 8th bit set if the source encoding isn't US-ASCII" # hex escapes compile UTF-8-decoded: the raw 8th-bit byte and its source file's encoding tag never reach the literal
  fails "String#encoding returns the given encoding if #encode!has been called" # String#encode! is an unsupported mutable String method
  fails "String#force_encoding does not transcode self" # force_encoding on a primitive answers a tagged copy: the byte spelling and the decoded character compare equal in String#==
  fails "String#force_encoding sets the encoding even if the String contents are invalid in that encoding" # force_encoding on a primitive answers a tagged copy: the receiver keeps its tag, and valid_encoding? cannot see the byte-invalid content
  fails "String#index with Regexp raises an Encoding::CompatibilityError if the encodings are incompatible" # searching concatenates tagged strings without raising on incompatible tags
  fails "String#index with String raises an Encoding::CompatibilityError if the encodings are incompatible" # searching concatenates tagged strings without raising on incompatible tags
  fails "String#insert with index, other inserts a character into a multibyte encoded string" # String#insert is an unsupported mutable String method
  fails "String#insert with index, other raises an Encoding::CompatibilityError if the encodings are incompatible" # String#insert is an unsupported mutable String method
  fails "String#insert with index, other returns a String in the compatible encoding" # String#insert is an unsupported mutable String method
  fails "String#length returns the length of the new self after encoding is changed" # length counts characters; the retagged String's byte length is CRuby's byte model
  fails "String#ljust with length, padding with width, pattern raises an Encoding::CompatibilityError if the encodings are incompatible" # padding concatenates tagged strings without raising on incompatible tags
  fails "String#rindex with Regexp raises an Encoding::CompatibilityError if the encodings are incompatible" # searching concatenates tagged strings without raising on incompatible tags
  fails "String#rjust with length, padding with width, pattern raises an Encoding::CompatibilityError if the encodings are incompatible" # padding concatenates tagged strings without raising on incompatible tags
  fails "String#valid_encoding? returns false if a valid String had an invalid character appended to it" # valid_encoding? over characters cannot see the appended byte's invalidity
  fails "String#valid_encoding? returns true for all encodings self is valid in" # the byte-validity walk names CRuby-only codecs (Big5, CP949, ...) and compares bytes
  fails "String#valid_encoding? returns true if an invalid string is appended another invalid one but both make a valid string" # valid_encoding? over characters cannot see the appended byte's invalidity
end
