# NOTE: run npm run format-filters after changing this file
opal_filter "String" do
  fails "String#% %c raises error when a codepoint isn't representable in an encoding of a format string" # Expected RangeError(/out of char range/) but no exception was raised ("\x{0506}" was returned)
  fails "String#% %c uses the encoding of the format string to interpret codepoints" # Exception: Invalid code point 9415601
  fails "String#% can produce a string with invalid encoding" # Expected #<Encoding:ASCII-8BIT> == #<Encoding:UTF-8> to be truthy but was false
  fails "String#% integer formats d works well with large numbers" # Expected "1234567890987654400" == "1234567890987654321" to be truthy but was false
  fails "String#% integer formats i works well with large numbers" # Expected "1234567890987654400" == "1234567890987654321" to be truthy but was false
  fails "String#% integer formats u works well with large numbers" # Expected "1234567890987654400" == "1234567890987654321" to be truthy but was false
  fails "String#% other formats c raises TypeError if converting to String with to_str returns non-String" # Expected TypeError(/can't convert BasicObject into String/) but no exception was raised ("f" was returned)
  fails "String#% output's encoding raises if a compatible encoding can't be found" # Expected CompatibilityError but no exception was raised ("hello world" was returned)
  fails "String#% raises Encoding::CompatibilityError if both encodings are ASCII compatible and there are not ASCII characters" # Expected CompatibilityError but no exception was raised ("\xC4 \x{0204}" was returned)
  fails "String#% supports negative bignums with %u or %d" # Expected "-18446744073709552000" == "-18446744073709551621" to be truthy but was false
  fails "String#* raises a RangeError when given integer is a Bignum" # Expected RangeError but no exception was raised ("" was returned)
  fails "String#+ when self and the argument are in different ASCII-compatible encodings raises Encoding::CompatibilityError if neither are ASCII-only" # Expected CompatibilityError but no exception was raised ("éé" was returned)
  fails "String#+ when self and the argument are in different ASCII-compatible encodings uses the argument's encoding if self is ASCII-only" # Expected #<Encoding:UTF-8> == #<Encoding:ISO-8859-1> to be truthy but was false
  fails "String#+ when self is in an ASCII-incompatible encoding incompatible with the argument's encoding raises Encoding::CompatibilityError if neither are empty" # Expected CompatibilityError but no exception was raised ("xy" was returned)
  fails "String#+ when the argument is in an ASCII-incompatible encoding incompatible with self's encoding raises Encoding::CompatibilityError if neither are empty" # Expected CompatibilityError but no exception was raised ("xy" was returned)
  fails "String#+@ if file has no frozen_string_literal magic comment returns mutable copy of a literal" # CRuby 3.4+ copies "optimized" literals through +@; Opal tags no literal marker, so a literal is indistinguishable from a runtime mutable string (the frozen-literal model gap)
  fails "String#-@ does not deduplicate a frozen string when it has instance variables" # Exception: Cannot create property 'a' on string 'this string is frozen'
  fails "String#-@ returns the same object for equal unfrozen strings" # Expected "this is a string".equal? "this is a string" to be falsy but was true
  fails "String#<< with Integer returns a BINARY string if self is US-ASCII and the argument is between 128-255 (inclusive)" # Expected #<Encoding:US-ASCII> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "String#<=> with String compares the indices of the encodings when the strings have identical non-ASCII-compatible bytes" # Expected 0 == -1 to be truthy but was false
  fails "String#== considers encoding compatibility" # Expected true == false to be truthy but was false
  fails "String#== considers encoding difference of incompatible string" # Expected true == false to be truthy but was false
  fails "String#append_bytes accepts variadic String or Integer arguments" # Expected "hello" == "hello\xE2\x82\f+\xAC" to be truthy but was false
  fails "String#append_bytes allows creating broken strings in UTF8" # Expected true == false to be truthy but was false
  fails "String#append_bytes allows creating broken strings in UTF_32" # Expected true == false to be truthy but was false
  fails "String#append_bytes doesn't allow to mutate frozen strings" # Expected FrozenError but no exception was raised ("helloâ\u0082" was returned)
  fails "String#append_bytes truncates integers to the least significant byte" # Expected [] == [49, 50, 51, 0, 1] to be truthy but was false
  fails "String#append_bytes wraps negative integers" # Expected [] == [255, 0, 255] to be truthy but was false
  fails "String#bit_clear clears a bit in LSB-first order by default and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear clears a bit in MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear clears a region given as a Range" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear clears a region given as offset and length and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear preserves byte order when using MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear raises an ArgumentError for a negative length" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear raises an IndexError for an out of range bit offset" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_clear raises an IndexError when a region extends past the end" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count accepts lsb_first for a whole-string count but does not use it" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count clamps a region that extends past the end of the string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count counts the set bits in a region given as a Range" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count counts the set bits in a region given as offset and length" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count interprets a non-byte-aligned region according to lsb_first" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count raises an ArgumentError for a lone offset without a length" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count raises for an invalid region" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_count returns the number of set bits in the string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip flips a bit in LSB-first order by default and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip flips a bit in MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip flips a region given as a Range" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip flips a region given as offset and length and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip preserves byte order when using MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip raises an ArgumentError for a negative length" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip raises an IndexError for an out of range bit offset" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_flip raises an IndexError when a region extends past the end" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_get preserves byte order when using MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_get raises an ArgumentError for an invalid lsb_first value" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_get raises an IndexError for a negative bit offset" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_get returns 0 or 1 for a bit offset in LSB-first order by default" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_get returns 0 or 1 for a bit offset in MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_get returns nil for a bit offset beyond the string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set preserves byte order when using MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set raises an ArgumentError for a negative length" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set raises an IndexError for an out of range bit offset" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set raises an IndexError when a region extends past the end" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set sets a bit in LSB-first order by default and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set sets a bit in MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set sets a region given as a Range" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set sets a region given as offset and length and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set? preserves byte order when using MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set? raises an ArgumentError for an invalid lsb_first value" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set? raises an IndexError for a negative bit offset" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set? returns nil for a bit offset beyond the string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set? returns true or false for a bit offset in LSB-first order by default" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bit_set? returns true or false for a bit offset in MSB-first order" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_and converts the argument with to_str" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_and raises an ArgumentError if byte sizes differ" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_and returns a BINARY string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_and returns a new string containing the byte-wise AND with another string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_and! raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_and! replaces self with the byte-wise AND and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_not returns a BINARY string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_not returns a new string with every bit inverted" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_not! inverts every bit in self and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_not! raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_or converts the argument with to_str" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_or raises an ArgumentError if byte sizes differ" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_or returns a BINARY string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_or returns a new string containing the byte-wise OR with another string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_or! raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_or! replaces self with the byte-wise OR and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_xor converts the argument with to_str" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_xor raises an ArgumentError if byte sizes differ" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_xor returns a BINARY string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_xor returns a new string containing the byte-wise XOR with another string" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_xor! raises a FrozenError if self is frozen" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#bitwise_xor! replaces self with the byte-wise XOR and returns self" # B4 pending: Ruby 4.1 String bit operations (the bang pair will stay filtered as the mutation gap)
  fails "String#byteindex raises on type errors raises a TypeError if passed a Symbol" # Symbol is String, so a Symbol pattern cannot be refused with a TypeError
  fails "String#byteindex with Regexp supports \\G which matches at the given start offset" # Expected nil == 5 to be truthy but was false
  fails "String#byteindex with String raises an Encoding::CompatibilityError if the encodings are incompatible" # Expected CompatibilityError but no exception was raised (3 was returned)
  fails "String#byteindex with multibyte codepoints raises an Encoding::CompatibilityError if the encodings are incompatible" # Expected CompatibilityError("incompatible encoding regexp match (EUC-JP regexp with UTF-8 string)") but no exception was raised (3 was returned)
  fails "String#byterindex with object raises on type errors raises a TypeError if passed a Symbol" # Symbol is String, so a Symbol pattern cannot be refused with a TypeError
  fails "String#byterindex with object with multibyte codepoints raises an Encoding::CompatibilityError if the encodings are incompatible" # Expected CompatibilityError("incompatible encoding regexp match (EUC-JP regexp with UTF-8 string)") but no exception was raised (3 was returned)
  fails "String#byteslice on non ASCII strings returns byteslice of unicode strings" # Opal Strings hold characters, not UTF-8 bytes, so a byte-indexed slice cannot reach inside one character
  fails "String#bytesplice mutates self with substring and str index/length" # Expected "hexxlo".equal? "hello" to be truthy but was false
  fails "String#bytesplice mutates self with substring and str range" # Expected "heyzlo".equal? "hello" to be truthy but was false
  fails "String#bytesplice mutates self" # Expected "hexxxlo".equal? "hello" to be truthy but was false
  fails "String#bytesplice raises when string is frozen and str index/length" # Expected FrozenError("can't modify frozen String: \"hello\"") but no exception was raised ("hexlo" was returned)
  fails "String#bytesplice raises when string is frozen and str range" # Expected FrozenError("can't modify frozen String: \"hello\"") but no exception was raised ("heyzlo" was returned)
  fails "String#bytesplice raises when string is frozen" # Expected FrozenError("can't modify frozen String: \"hello\"") but no exception was raised ("hexxxlo" was returned)
  fails "String#capitalize! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#casecmp independent of case returns nil if incompatible encodings" # Expected -1 == nil to be truthy but was false
  fails "String#casecmp? independent of case returns nil if incompatible encodings" # Expected false == nil to be truthy but was false
  fails "String#chars works if the String's contents is invalid for its encoding" # Expected true == false to be truthy but was false
  fails "String#chomp when passed no argument returns a copy of the String when it is not modified" # Expected "abc".equal? "abc" to be falsy but was true
  fails "String#chomp! raises a FrozenError on a frozen instance when it is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#chomp! raises a FrozenError on a frozen instance when it would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#chop! raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#chop! raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#clear raises a FrozenError if self is frozen" # Expected FrozenError but no exception was raised ("" was returned)
  fails "String#clone calls #initialize_copy on the new instance" # Expected nil == 2504 to be truthy but was false
  fails "String#clone copies singleton methods" # TypeError: can't define singleton
  fails "String#codepoints raises an ArgumentError if self's encoding is invalid and a block is given" # Expected true == false to be truthy but was false
  fails "String#codepoints raises an ArgumentError when no block is given if self has an invalid encoding" # Expected true == false to be truthy but was false
  fails "String#codepoints raises an ArgumentError when self has an invalid encoding and a method is called on the returned Enumerator" # Expected true == false to be truthy but was false
  fails "String#codepoints returns individual bytes for dummy encodings UTF-16 and UTF-32" # dummy non-UTF encodings with a byte view are not modeled (the encoding model gap)
  fails "String#concat with Integer returns a BINARY string if self is US-ASCII and the argument is between 128-255 (inclusive)" # Expected #<Encoding:US-ASCII> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "String#count raises an Encoding::CompatibilityError when the encodings are incompatible" # Opal strings are UTF-8 internally: no cross-encoding content to conflict (the encoding model gap)
  fails "String#delete raises an Encoding::CompatibilityError when the encodings are incompatible" # Opal strings are UTF-8 internally: no cross-encoding content to conflict (the encoding model gap)
  fails "String#delete! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#delete_prefix! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#delete_suffix! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#downcase! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#dup calls #initialize_copy on the new instance" # Expected nil == 1776 to be truthy but was false
  fails "String#dup does not modify the original setbyte-mutated string when changing dupped string" # NotImplementedError: String#setbyte not supported. Mutable String methods are currently not supported in Opal.
  fails "String#each_byte keeps iterating from the old position (to new string end) when self changes" # NotImplementedError: String#insert not supported. Mutable String methods are currently not supported in Opal.
  fails "String#each_char works if the String's contents is invalid for its encoding" # Expected true == false to be truthy but was false
  fails "String#each_codepoint raises an ArgumentError if self's encoding is invalid and a block is given" # Expected true == false to be truthy but was false
  fails "String#each_codepoint raises an ArgumentError when self has an invalid encoding and a method is called on the returned Enumerator" # Expected true == false to be truthy but was false
  fails "String#each_codepoint returns individual bytes for dummy encodings UTF-16 and UTF-32" # dummy non-UTF encodings with a byte view are not modeled (the encoding model gap)
  fails "String#each_codepoint when no block is given returned Enumerator size should return the size of the string even when the string has an invalid encoding" # Expected true == false to be truthy but was false
  fails "String#each_codepoint when no block is given returns an Enumerator even when self has an invalid encoding" # Expected true == false to be truthy but was false
  fails "String#each_grapheme_cluster returns a different character if the String is transcoded" # Expected ["\x{AC20}"] == ["\xA4"] to be truthy but was false
  fails "String#each_grapheme_cluster uses the String's encoding to determine what characters it contains" # Expected ["𤭢"] == ["\xF0", "\xA4", "\xAD", "\xA2"] to be truthy but was false
  fails "String#each_grapheme_cluster works if the String's contents is invalid for its encoding" # Expected true == false to be truthy but was false
  fails "String#each_line does not split lines for dummy UTF-16" # dummy UTF-16 content is stored as UTF-8 text, not bytes: the split has nothing to see (the encoding model gap)
  fails "String#each_line raises Encoding::ConverterNotFoundError for dummy UTF-7" # Opal never transcodes on split: no converter is consulted (the encoding model gap)
  fails "String#encoding for Strings with \\x escapes returns BINARY when an escape creates a byte with the 8th bit set if the source encoding is US-ASCII" # Expected #<Encoding:US-ASCII> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "String#end_with? checks that we are starting to match at the head of a character" # Expected "\xD8\x00\xDC\x00".end_with? "\xDC\x00" to be falsy but was true
  fails "String#end_with? raises an Encoding::CompatibilityError if the encodings are incompatible" # Expected CompatibilityError but no exception was raised (false was returned)
  fails "String#eql? considers encoding compatibility" # Expected true == false to be truthy but was false
  fails "String#eql? considers encoding difference of incompatible string" # Expected true == false to be truthy but was false
  fails "String#force_encoding raises a FrozenError if self is frozen" # Expected FrozenError but no exception was raised ("abcd" was returned)
  fails "String#force_encoding with a special encoding name defaults to BINARY if special encoding name is not set" # ArgumentError: not a encoding name undefined
  fails "String#freeze doesn't produce the same object for different instances of literals in the source" # Expected "abc".equal? "abc" to be falsy but was true
  fails "String#grapheme_clusters returns a different character if the String is transcoded" # Expected ["\x{AC20}"] == ["\xA4"] to be truthy but was false
  fails "String#grapheme_clusters uses the String's encoding to determine what characters it contains" # Expected ["𤭢"] == ["\xF0", "\xA4", "\xAD", "\xA2"] to be truthy but was false
  fails "String#grapheme_clusters works if the String's contents is invalid for its encoding" # Expected true == false to be truthy but was false
  fails "String#gsub with pattern and block does not set $~ for procs created from methods" # Expected "he<l><l>o" == "he<unset><unset>o" to be truthy but was false
  fails "String#gsub with pattern and block raises an Encoding::CompatibilityError if the encodings are not compatible" # Expected CompatibilityError but no exception was raised ("hРусскийРусскийëРусскийРусскийo" was returned)
  fails "String#gsub with pattern and block replaces the incompatible part properly even if the encodings are not compatible" # Expected #<Encoding:UTF-8> == #<Encoding:ISO-8859-5> to be truthy but was false
  fails "String#gsub with pattern and block uses the compatible encoding if they are compatible" # Expected #<Encoding:UTF-8> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "String#gsub with pattern and replacement handles a pattern in a superset encoding" # Expected #<Encoding:UTF-8> == #<Encoding:US-ASCII> to be truthy but was false
  fails "String#gsub with pattern and replacement replaces \\k named backreferences with the regexp's corresponding capture" # Expected "h<\\k<foo>>ll<\\k<foo>>" == "h<e>ll<o>" to be truthy but was false
  fails "String#gsub with pattern and replacement supports \\G which matches at the beginning of the remaining (non-matched) string" # Expected "hello homely world. hah!" == "huh? huh? world. hah!" to be truthy but was false
  fails "String#gsub! with pattern and block raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#gsub! with pattern and replacement raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#include? with String raises an Encoding::CompatibilityError if the encodings are incompatible" # Expected CompatibilityError but no exception was raised (false was returned)
  fails "String#initialize with no arguments does not raise an exception when frozen" # Expected nil.equal? "hello" to be truthy but was false
  fails "String#insert with index, other raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#insert with index, other should not call subclassed string methods" # NotImplementedError: String#insert not supported. Mutable String methods are currently not supported in Opal.
  fails "String#inspect works for broken US-ASCII strings" # Expected "\"\\xA9\"" == "\"\\xC2\\xA9\"" to be truthy but was false
  fails "String#length adds 1 (and not 2) for a incomplete surrogate in UTF-16" # Expected 2 == 1 to be truthy but was false
  fails "String#length adds 1 for a broken sequence in UTF-32" # Expected 4 == 1 to be truthy but was false
  fails "String#length returns the correct length after force_encoding(BINARY)" # Expected 2 == 4 to be truthy but was false
  fails "String#lines does not split lines for dummy UTF-16" # dummy UTF-16 content is stored as UTF-8 text, not bytes: the split has nothing to see (the encoding model gap)
  fails "String#lines raises Encoding::ConverterNotFoundError for dummy UTF-7" # Opal never transcodes on split: no converter is consulted (the encoding model gap)
  fails "String#ljust with length, padding with width, pattern returns a String in the compatible encoding" # Expected #<Encoding:IBM437>.equal? #<Encoding:UTF-8> to be truthy but was false
  fails "String#lstrip! raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#lstrip! raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#ord raises ArgumentError if the character is broken" # Expected ArgumentError("invalid byte sequence in US-ASCII") but no exception was raised (169 was returned)
  fails "String#partition with String handles a pattern in a superset encoding" # Expected #<Encoding:UTF-8> == #<Encoding:US-ASCII> to be truthy but was false
  fails "String#partition with String returns String instances when called on a subclass" # Expected "hello".instance_of? String to be truthy but was false
  fails "String#prepend raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#reverse works with a broken string" # Expected true == false to be truthy but was false
  fails "String#reverse! raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#reverse! raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#rindex with String raises an Encoding::CompatibilityError if the encodings are incompatible" # Expected CompatibilityError("incompatible character encodings: ISO-2022-JP and EUC-JP") but no exception was raised (1 was returned)
  fails "String#rjust with length, padding with width, pattern returns a String in the compatible encoding" # Expected #<Encoding:IBM437>.equal? #<Encoding:UTF-8> to be truthy but was false
  fails "String#rpartition with String handles a pattern in a superset encoding" # Expected #<Encoding:UTF-8> == #<Encoding:US-ASCII> to be truthy but was false
  fails "String#rpartition with String returns String instances when called on a subclass" # Expected "hello".instance_of? String to be truthy but was false
  fails "String#rpartition with String returns new object if doesn't match" # Expected "hello".equal? "hello" to be falsy but was true
  fails "String#rstrip! raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#rstrip! raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#rstrip! raises an Encoding::CompatibilityError if the last non-space codepoint is invalid" # Expected true == false to be truthy but was false
  fails "String#scrub with a block replaces invalid byte sequences using a custom encoding" # Expected "\u0080\u0080" == "€€" to be truthy but was false
  fails "String#scrub with a block replaces invalid byte sequences" # Expected "abcあã\u0080" == "abcあ<e380>" to be truthy but was false
  fails "String#scrub with a custom replacement raises ArgumentError for replacements with an invalid encoding" # Expected ArgumentError but no exception was raised ("foo\u0081" was returned)
  fails "String#scrub with a custom replacement replaces an incomplete character at the end with a single replacement" # Expected "ã\u0080" == "*" to be truthy but was false
  fails "String#scrub with a custom replacement replaces invalid byte sequences in frozen strings" # Expected "abcあ\u0081" == "abcあ*" to be truthy but was false
  fails "String#scrub with a custom replacement replaces invalid byte sequences" # Expected "abcあ\u0081" == "abcあ*" to be truthy but was false
  fails "String#scrub with a default replacement replaces invalid byte sequences in lazy substrings" # Expected "bcあ\u0081de" == "bcあ\uFFFDde" to be truthy but was false
  fails "String#scrub with a default replacement replaces invalid byte sequences when using ASCII as the input encoding" # Expected "abc???" == "abc?????" to be truthy but was false
  fails "String#scrub with a default replacement replaces invalid byte sequences" # Expected "abcあ\u0081" == "abcあ\uFFFD" to be truthy but was false
  fails "String#setbyte raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! Range raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! Range raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! with Regexp raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! with Regexp raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! with Regexp, index raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! with String raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! with index raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#slice! with index, length raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#split with Regexp allows concurrent Regexp calls in a shared context" # NotImplementedError: Thread creation not available
  fails "String#split with Regexp raises a TypeError when not called with nil, String, or Regexp" # Expected TypeError but no exception was raised (["he", "o"] was returned)
  fails "String#split with Regexp returns String instances based on self" # Expected "x:y:z:".instance_of? String to be truthy but was false
  fails "String#split with Regexp returns an ArgumentError if an invalid UTF-8 string is supplied" # NotImplementedError: String#chop! not supported. Mutable String methods are currently not supported in Opal.
  fails "String#split with Regexp throws an ArgumentError if the string  is not a valid" # Expected ArgumentError but no exception was raised ([] was returned)
  fails "String#split with String raises a RangeError when the limit is larger than int" # Expected RangeError but no exception was raised (["a,b"] was returned)
  fails "String#split with String returns String instances based on self" # Expected "x.y.z.".instance_of? String to be truthy but was false
  fails "String#split with String throws an ArgumentError if the pattern is not a valid string" # Expected ArgumentError but no exception was raised (["проверка"] was returned)
  fails "String#split with String throws an ArgumentError if the string  is not a valid" # Expected ArgumentError but no exception was raised (["ß"] was returned)
  fails "String#split with String when $; is not nil warns" # Expected warning to match: /warning: \$; is set to non-nil value/ but got: ""
  fails "String#squeeze raises an Encoding::CompatibilityError when the encodings are incompatible" # Opal strings are UTF-8 internally: no cross-encoding content to conflict (the encoding model gap)
  fails "String#squeeze! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#strip! raises a FrozenError on a frozen instance that is modified" # Expected FrozenError but got: NotImplementedError
  fails "String#strip! raises a FrozenError on a frozen instance that would not be modified" # Expected FrozenError but got: NotImplementedError
  fails "String#sub with pattern, replacement handles a pattern in a superset encoding" # Expected #<Encoding:UTF-8> == #<Encoding:US-ASCII> to be truthy but was false
  fails "String#sub with pattern, replacement returns a copy of self when no modification is made" # Expected "hello".equal? "hello" to be falsy but was true
  fails "String#sub with pattern, replacement supports \\G which matches at the beginning of the string" # Expected "hello world!" == "hi world!" to be truthy but was false
  fails "String#sub! with pattern and block raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#sub! with pattern, replacement raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#swapcase! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#to_sym ignores existing symbols with different encoding" # Expected #<Encoding:UTF-8> == #<Encoding:ISO-8859-1> to be truthy but was false
  fails "String#to_sym raises an EncodingError for UTF-8 String containing invalid bytes" # Expected "\xC3".valid_encoding? to be falsy but was true
  fails "String#to_sym returns a US-ASCII Symbol for a UTF-8 String containing only US-ASCII characters" # Expected #<Encoding:UTF-8> == #<Encoding:US-ASCII> to be truthy but was false
  fails "String#to_sym returns a US-ASCII Symbol for a binary String containing only US-ASCII characters" # Expected #<Encoding:UTF-8> == #<Encoding:US-ASCII> to be truthy but was false
  fails "String#to_sym returns a UTF-16LE Symbol for a UTF-16LE String containing non US-ASCII characters" # Expected #<Encoding:UTF-8> == #<Encoding:UTF-16LE> to be truthy but was false
  fails "String#to_sym returns a binary Symbol for a binary String containing non US-ASCII characters" # Expected #<Encoding:UTF-8> == #<Encoding:ASCII-8BIT> to be truthy but was false
  fails "String#tr hash form raises ArgumentError the string encoding is broken" # Expected ArgumentError but got: CompatibilityError, same "\xFF" literal tagging gap as the two-argument line above
  fails "String#tr hash form raises Encoding::CompatibilityError when either keys or values have an incompatible encoding" # Opal's Hash key model keeps primitive Strings: a boxed "é".encode(ISO_8859_1) key arrives UTF-8, so the clash the example pins cannot form
  fails "String#tr hash form works with multi-byte encodings" # same Hash key-model gap: the UTF-16LE-tagged keys arrive UTF-8 against the UTF-16LE receiver
  fails "String#tr raises an ArgumentError when the receiver has broken encoding" # Expected ArgumentError but got: CompatibilityError
  fails "String#tr! raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#tr_s! raises a FrozenError if self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#unicode_normalize raises an Encoding::CompatibilityError if string is not in an unicode encoding" # Expected CompatibilityError but no exception was raised ("à" was returned)
  fails "String#unicode_normalized? raises an Encoding::CompatibilityError if the string is not in an unicode encoding" # Expected CompatibilityError but no exception was raised (true was returned)
  fails "String#unicode_normalized? returns true if str is in Unicode normalization form (nfc)" # NotImplementedError: String#unicode_normalize! not supported. Mutable String methods are currently not supported in Opal.
  fails "String#unicode_normalized? returns true if str is in Unicode normalization form (nfd)" # NotImplementedError: String#unicode_normalize! not supported. Mutable String methods are currently not supported in Opal.
  fails "String#unicode_normalized? returns true if str is in Unicode normalization form (nfkc)" # NotImplementedError: String#unicode_normalize! not supported. Mutable String methods are currently not supported in Opal.
  fails "String#unicode_normalized? returns true if str is in Unicode normalization form (nfkd)" # NotImplementedError: String#unicode_normalize! not supported. Mutable String methods are currently not supported in Opal.
  fails "String#unpack when the offset is negative raises an ArgumentError if it is less than -length" # B3 pending: Ruby 4.1 negative unpack offset counting from the end
  fails "String#unpack when the offset is negative starts unpacking from the end" # B3 pending: Ruby 4.1 negative unpack offset counting from the end
  fails "String#unpack with format 'M' unpacks incomplete escape sequences as literal characters" # Expected ["foo"] == ["foo="] to be truthy but was false
  fails "String#unpack with format 'Z' does not advance past the null byte when given a 'Z' format specifier" # RuntimeError: Unsupported unpack directive "x" (no chunk reader defined)
  fails "String#unpack1 when the offset is negative raises an ArgumentError if it is less than -length" # B3 pending: Ruby 4.1 negative unpack offset counting from the end
  fails "String#unpack1 when the offset is negative starts unpacking from the end" # B3 pending: Ruby 4.1 negative unpack offset counting from the end
  fails "String#upcase! raises a FrozenError when self is frozen" # Expected FrozenError but got: NotImplementedError
  fails "String#upto raises Encoding::CompatibilityError when incompatible characters are given" # Expected CompatibilityError("incompatible character encodings: EUC-JP and ISO-2022-JP") but no exception was raised ("a" was returned)
  fails "String#valid_encoding? returns true for IBM720 encoding self is valid in" # ArgumentError: unknown encoding name - CP720
  fails "String.new is called on subclasses" # Expected "subclass" == "" to be truthy but was false
  fails "String.new returns a binary String" # Expected #<Encoding:UTF-8> == #<Encoding:ASCII-8BIT> to be truthy but was false
end
