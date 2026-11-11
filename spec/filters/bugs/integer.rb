# NOTE: run npm run format-filters after changing this file
opal_filter "Integer" do
  fails "Integer is the class of both small and large integers" # Expected Number to be identical to Integer
  fails "Integer#% fixnum returns the modulus obtained from dividing self by the given argument" # Expected -0.0 == -18446744073709552000 to be truthy but was false
  fails "Integer#& bignum returns self bitwise AND other when both are negative and a multiple in bitsize of Fixnum::MIN" # Expected 0 == -9.903520314283042e+27
  fails "Integer#& fixnum raises a TypeError when passed a Float" # Expected TypeError but no exception was raised (3 was returned)
  fails "Integer#& fixnum returns self bitwise AND other when one operand is negative" # Expected 0 == 8589934592
  fails "Integer#** bignum raises an ArgumentError when Bignum result exceeds the limit" # Expected ArgumentError but no exception was raised (Infinity was returned)
  fails "Integer#** bignum returns an Integer for large Bignum results exceeding the old limit" # Expected Infinity.is_a? Integer
  fails "Integer#** bignum switch to a Float when the values is too big" # Expected warning to match: /warning: in a\*\*b, b may be too big/ but got: ""
  fails "Integer#** fixnum raises a ZeroDivisionError for 0 ** -1" # Expected ZeroDivisionError but no exception was raised (Infinity was returned)
  fails "Integer#** fixnum raises an ArgumentError when the result size exceeds the limit" # Expected ArgumentError but no exception was raised (Infinity was returned)
  fails "Integer#** fixnum returns Float::INFINITY when the number is too big" # Expected warning to match: /warning: in a\*\*b, b may be too big/ but got: ""
  fails "Integer#** fixnum returns an Integer for results larger than the old 32MB limit" # Expected Infinity.is_a? Integer
  fails "Integer#** fixnum returns self raised to the given power" # Exception: Maximum call stack size exceeded
  fails "Integer#+ can be redefined" # NoMethodError: undefined method `tmp' for #<MSpecEnv:0x41850 @method="+" @object=nil>
  fails "Integer#/ bignum preservers sign correctly" # Expected 2.168404344971009e-19 == 0
  fails "Integer#/ fixnum coerces fixnum and return self divided by other" # Expected 5.421010862427522e-20 == 0 to be truthy but was false
  fails "Integer#/ fixnum preservers sign correctly" # Expected 1.3333333333333333 == 1
  fails "Integer#/ fixnum raises a ZeroDivisionError if the given argument is zero and not a Float" # Expected ZeroDivisionError but no exception was raised (Infinity was returned)
  fails "Integer#/ fixnum returns result the same class as the argument" # Expected 1.5 == 1 to be truthy but was false
  fails "Integer#/ fixnum returns self divided by the given argument" # Expected 1.5 == 1 to be truthy but was false
  fails "Integer#/ fixnum supports dividing negative numbers" # Expected -0.1 == -1 to be truthy but was false
  fails "Integer#<=> bignum with a Float does not lose precision for values that don't fit in a double" # Expected 0 == 1
  fails "Integer#== bignum does not lose precision when comparing with a Float" # Expected true == false
  fails "Integer#=== is an alias of Integer#==" # Expected #<UnboundMethod: Integer#=== (defined in Kernel in <internal:corelib/kernel.rb>:43)> == #<UnboundMethod: Integer#== (defined in Comparable in <internal:corelib/comparable.rb>:34)>
  fails "Integer#[] fixnum when index and length passed ensures n[i, len] equals to (n >> i) & ((1 << len) - 1)" # ArgumentError: [Number#[]] wrong number of arguments (given 2, expected 1)
  fails "Integer#[] fixnum when index and length passed ignores negative length" # ArgumentError: [Number#[]] wrong number of arguments (given 2, expected 1)
  fails "Integer#[] fixnum when index and length passed moves start position to the most significant bits when negative index passed" # ArgumentError: [Number#[]] wrong number of arguments (given 2, expected 1)
  fails "Integer#[] fixnum when index and length passed returns specified number of bits from specified position" # ArgumentError: [Number#[]] wrong number of arguments (given 2, expected 1)
  fails "Integer#[] fixnum when range passed ensures n[i..] equals to (n >> i)" # TypeError: no implicit conversion of Range into Integer
  fails "Integer#[] fixnum when range passed ensures n[i..j] equals to (n >> i) & ((1 << (j - i + 1)) - 1)" # TypeError: no implicit conversion of Range into Integer
  fails "Integer#[] fixnum when range passed ignores upper boundary smaller than lower boundary" # TypeError: no implicit conversion of Range into Integer
  fails "Integer#[] fixnum when range passed moves lower boundary to the most significant bits when negative value passed" # ArgumentError: [Number#[]] wrong number of arguments (given 2, expected 1)
  fails "Integer#[] fixnum when range passed raises FloatDomainError if any boundary is infinity" # Expected FloatDomainError (/Infinity/) but got: TypeError (no implicit conversion of Range into Integer)
  fails "Integer#[] fixnum when range passed returns bits specified by range" # TypeError: no implicit conversion of Range into Integer
  fails "Integer#[] fixnum when range passed when passed (..i) raises ArgumentError if any of i bit equals 1" # Expected ArgumentError (/The beginless range for Integer#\[\] results in infinity/) but got: TypeError (no implicit conversion of Range into Integer)
  fails "Integer#[] fixnum when range passed when passed (..i) returns 0 if all i bits equal 0" # TypeError: no implicit conversion of Range into Integer
  fails "Integer#^ fixnum raises a TypeError when passed a Float" # Expected TypeError but no exception was raised (0 was returned)
  fails "Integer#^ fixnum returns self bitwise EXCLUSIVE OR other" # Expected 5 == 18446744078004520000 to be truthy but was false
  fails "Integer#^ fixnum returns self bitwise XOR other when one operand is negative" # Expected -3 == -8589934593 to be truthy but was false
  fails "Integer#allbits? handles negative values using two's complement notation" # (2**64) + n collapses onto one double: Opal's Integer cannot tell the operands apart
  fails "Integer#allbits? returns true if and only if all the bits of the argument are set in the receiver" # (2**64) + n collapses onto one double: Opal's Integer cannot tell the operands apart
  fails "Integer#anybits? returns true if and only if all the bits of the argument are set in the receiver" # (2**64) + n collapses onto one double: Opal's Integer cannot tell the operands apart
  fails "Integer#ceil with precision precision is negative returns 10**precision.abs when precision.abs has more digits than self" # Expected 99999999999999980000 == 100000000000000000000
  fails "Integer#ceildiv returns a quotient of division which is rounded up to the nearest integer" # NoMethodError: undefined method `ceildiv' for 0
  fails "Integer#chr with an encoding argument raises RangeError if self is invalid as a codepoint in the specified encoding" # NotImplementedError: SHIFT_JIS 0x80 is not rejected by the WHATWG decoder
  fails "Integer#chr with an encoding argument raises a RangeError is self is less than 0" # NotImplementedError: String#<< not supported. Mutable String methods are currently not supported in Opal.
  fails "Integer#chr with an encoding argument returns a String encoding self interpreted as a codepoint in the CESU-8 encoding" # NameError: uninitialized constant Encoding::CESU_8
  fails "Integer#chr with an encoding argument returns a new String for each call" # Expected " " not to be identical to " "
  fails "Integer#chr without argument raises a RangeError is self is less than 0" # NotImplementedError: String#<< not supported. Mutable String methods are currently not supported in Opal.
  fails "Integer#chr without argument returns a new String for each call" # Expected "R" not to be identical to "R"
  fails "Integer#chr without argument when Encoding.default_internal is nil raises a RangeError is self is greater than 255" # NotImplementedError: String#<< not supported. Mutable String methods are currently not supported in Opal.
  fails "Integer#coerce bigdecimal produces Floats" # Expected Number == Float to be truthy but was false
  fails "Integer#coerce fixnum raises a TypeError when given an Object that does not respond to #to_f" # Expected TypeError but got: ArgumentError (invalid value for Float(): "test")
  fails "Integer#coerce fixnum when given a Fixnum returns an array containing two Fixnums" # Expected [Number, Number] == [Integer, Integer] to be truthy but was false
  fails "Integer#div fixnum calls #coerce and #div if argument responds to #coerce" # Mock 'x' expected to receive div(#<MockObject:0x22a30 @name="y" @null=nil>) exactly 1 times but received it 0 times
  fails "Integer#divmod fixnum raises a TypeError when given a non-Integer" # Expected TypeError but got: NoMethodError (undefined method `nan?' for #<MockObject:0x270c8 @name="10" @null=nil>)
  fails "Integer#eql? bignum returns false for a Float with the same numeric value" # Expected true == false
  fails "Integer#eql? bignum returns false for a Rational with the same numeric value" # Expected true == false
  fails "Integer#eql? bignum returns false for a different Integer value" # Expected true == false
  fails "Integer#fdiv performs floating-point division between self bignum and a bignum" # Expected NaN == 500 to be truthy but was false
  fails "Integer#fdiv rounds to the correct float for bignum denominators" # Expected 0 == 1e-323 to be truthy but was false
  fails "Integer#fdiv rounds to the correct value for bignums" # Expected NaN == 11.11111111111111 to be truthy but was false
  fails "Integer#floor with precision precision is negative returns -(10**precision.abs) when self is negative and precision.abs is larger than the number digits of self" # Expected -99999999999999980000 == -100000000000000000000
  fails "Integer#inspect is an alias of Integer#to_s" # Expected #<UnboundMethod: Integer#inspect (defined in Kernel in <internal:corelib/kernel.rb>:851)> == #<UnboundMethod: Integer#to_s (defined in Kernel in <internal:corelib/kernel.rb>:1077)>
  fails "Integer#next is an alias of Integer#succ" # NameError: undefined method `next' for class `Integer'
  fails "Integer#nobits? returns true if and only if all no bits of the argument are set in the receiver" # (2**64) + n collapses onto one double: Opal's Integer cannot tell the operands apart
  fails "Integer#odd? fixnum returns true when self is an odd number" # Expected false to be true
  fails "Integer#pow one argument is passed bignum raises an ArgumentError when Bignum result exceeds the limit" # Expected ArgumentError but no exception was raised (Infinity was returned)
  fails "Integer#pow one argument is passed bignum returns an Integer for large Bignum results exceeding the old limit" # Expected Infinity.is_a? Integer
  fails "Integer#pow one argument is passed fixnum raises an ArgumentError when the result size exceeds the limit" # Expected ArgumentError but no exception was raised (Infinity was returned)
  fails "Integer#pow one argument is passed fixnum returns Float::INFINITY when the number is too big" # Expected warning to match: /warning: in a\*\*b, b may be too big/ but got: ""
  fails "Integer#pow one argument is passed fixnum returns an Integer for results larger than the old 32MB limit" # Expected Infinity.is_a? Integer
  fails "Integer#pow one argument is passed fixnum returns self raised to the given power" # Exception: Maximum call stack size exceeded
  fails "Integer#pow two arguments are passed raises a RangeError when the first argument is negative and the second argument is present" # Expected RangeError but got: TypeError (Integer#pow() 1st argument cannot be negative when 2nd argument specified)
  fails "Integer#round raises ArgumentError for an unknown rounding mode" # Expected ArgumentError (/invalid rounding mode: foo/) but got: ArgumentError ([Number#round] wrong number of arguments (given 2, expected -1))
  fails "Integer#round raises a RangeError when passed a beyond signed int" # Expected RangeError but no exception was raised (42 was returned)
  fails "Integer#round returns different rounded values depending on the half option" # ArgumentError: [Number#round] wrong number of arguments (given 2, expected -1)
  fails "Integer#round returns itself if passed a positive precision and the half option" # ArgumentError: [Number#round] wrong number of arguments (given 2, expected -1)
  fails "Integer#round returns itself rounded to nearest if passed a negative value" # Expected 0 to have same value and type as 2.9999999999999996e+71
  fails "Integer#size returns the number of bytes in the machine representation of self" # Expected 4 == 8
  fails "Integer#zero? Integer#zero? overrides Numeric#zero?" # Expected Number == Integer to be truthy but was false
  fails "Integer#| fixnum raises a TypeError when passed a Float" # Expected TypeError but no exception was raised (3 was returned)
  fails "Integer#| fixnum returns self bitwise OR other when one operand is negative" # Expected -3 == -8589934593 to be truthy but was false
  fails "Integer#| fixnum returns self bitwise OR other" # Expected 65535 == 18446744073709617000 to be truthy but was false
  fails "Integer.sqrt returns the integer square root of the argument" # TypeError: can't convert Number into Integer (Number#to_int gives Number)
end
