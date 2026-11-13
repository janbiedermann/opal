# NOTE: run npm run format-filters after changing this file
opal_filter "regular_expressions" do
  fails "Literal Regexps is frozen" # Expected /Hello/.frozen? to be truthy but was false
  fails "Regexp#encoding allows otherwise invalid characters if NOENCODING is specified" # NameError: uninitialized constant Regexp::NOENCODING
  fails "Regexp#encoding returns BINARY if the 'n' modifier is supplied and non-US-ASCII characters are present" # the n/e/s/u modifier encodings are not modeled: Opal drops the modifier and has no fixed-encoding Regexp
  fails "Regexp#encoding returns EUC_JP if the 'e' modifier is supplied" # the n/e/s/u modifier encodings are not modeled: Opal drops the modifier and has no fixed-encoding Regexp
  fails "Regexp#encoding returns UTF-8 if the 'u' modifier is supplied" # the n/e/s/u modifier encodings are not modeled: Opal drops the modifier and has no fixed-encoding Regexp
  fails "Regexp#encoding returns Windows-31J if the 's' modifier is supplied" # the n/e/s/u modifier encodings are not modeled: Opal drops the modifier and has no fixed-encoding Regexp
  fails "Regexp#encoding upgrades the encoding to that of an embedded String" # ArgumentError: unknown encoding name - euc-jp
  fails "Regexp#fixed_encoding? returns false by default" # NoMethodError: undefined method `fixed_encoding?' for /needle/
  fails "Regexp#fixed_encoding? returns false if the 'n' modifier was supplied to the Regexp" # NoMethodError: undefined method `fixed_encoding?' for /needle/
  fails "Regexp#fixed_encoding? returns true if the 'e' modifier was supplied to the Regexp" # NoMethodError: undefined method `fixed_encoding?' for /needle/
  fails "Regexp#fixed_encoding? returns true if the 's' modifier was supplied to the Regexp" # NoMethodError: undefined method `fixed_encoding?' for /needle/
  fails "Regexp#fixed_encoding? returns true if the 'u' modifier was supplied to the Regexp" # NoMethodError: undefined method `fixed_encoding?' for /needle/u
  fails "Regexp#fixed_encoding? returns true if the Regexp contains a UTF-8 literal" # NoMethodError: undefined method `fixed_encoding?' for /文字化け/
  fails "Regexp#fixed_encoding? returns true if the Regexp contains a \\u escape" # NoMethodError: undefined method `fixed_encoding?' for /needle \u{8768}/
  fails "Regexp#fixed_encoding? returns true if the Regexp was created with the Regexp::FIXEDENCODING option" # NameError: uninitialized constant Regexp::FIXEDENCODING
  fails "Regexp#hash is based on the text and options of Regexp" # Expected false == true to be truthy but was false
  fails "Regexp#hash returns the same value for two Regexps differing only in the /n option" # Expected false == true to be truthy but was false
  fails "Regexp#initialize raises a FrozenError on a Regexp literal" # TypeError: already initialized regexp - Opal's compiled regexp literals are not frozen
  fails "Regexp#inspect returns options in the order 'mixn'" # Expected "/(?:)/" == "//mixn" to be truthy but was false
  fails "Regexp#to_s deals properly with the two types of lookahead groups" # Expected "(?=5)" == "(?-mix:(?=5))" to be truthy but was false
  fails "Regexp#to_s returns a string in (?xxx:yyy) notation" # Expected "(?:.)" == "(?-mix:.)" to be truthy but was false
  fails "Regexp#to_s shows all options as excluded if none are selected" # Expected "abc" == "(?-mix:abc)" to be truthy but was false
  fails "Regexp#to_s shows non-included options after a - sign" # Expected "abc" == "(?i-mx:abc)" to be truthy but was false
  fails "Regexp#to_s shows the pattern after the options" # Expected "xyz" == "(?-mix:xyz)" to be truthy but was false
  fails "Regexp.compile given a non-String/Regexp raises TypeError if there is no #to_str method for non-String/Regexp argument" # Opal names the primitive class Number where CRuby says Integer in the coercion TypeError
  fails "Regexp.linear_time? accepts flags for string argument" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? return false if matching can't be done in linear time" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true for negative lookbehind" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true for non-recursive subexpression call" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true for positive lookahead with capture group" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true for positive lookahead" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true for positive lookbehind" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true if matching can be done in linear time for a binary Regexp" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? returns true if matching can be done in linear time" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.linear_time? warns about flags being ignored for regexp arguments" # NoMethodError: undefined method `linear_time?' for Regexp
  fails "Regexp.new given a non-String/Regexp raises TypeError if there is no #to_str method for non-String/Regexp argument" # Opal names the primitive class Number where CRuby says Integer in the coercion TypeError
  fails "Regexp.quote sets the encoding of the result to BINARY if any non-US-ASCII characters are present in an input String with invalid encoding" # Expected true to be false
end
