# NOTE: run npm run format-filters after changing this file
opal_filter "Integer" do
  fails "Integer is the class of both small and large integers" # Opal bridges every number to ::Number, so Integer.equal?(Integer) can never answer through the class object
  fails "Integer#% bignum returns the modulus obtained from dividing self by the given argument" # bignum-valued operands round to the nearest Double
  fails "Integer#& bignum returns self bitwise AND other when both operands are negative" # see the Integer#& bignum precision note
  fails "Integer#& bignum returns self bitwise AND other when one operand is negative" # see the Integer#& bignum precision note
  fails "Integer#& bignum returns self bitwise AND other" # JS bitwise operators truncate to int32; the BigInt walk over Doubles has no digits past 2**53
  fails "Integer#** bignum returns an Integer for large Bignum results exceeding the old limit" # a 5MB-bit answer has no Double; the model answers Infinity
  fails "Integer#** fixnum can raise -1 to a bignum safely" # 4611686018427387905 rounds to the even Double 2**62 in a literal, so the odd-parity answer is unreachable
  fails "Integer#** fixnum returns Float::INFINITY for 0 ** -1.0" # 0 ** -1 (ZeroDivisionError) and 0 ** -1.0 (Infinity) reach the same primitive
  fails "Integer#** fixnum returns an Integer for results larger than the old 32MB limit" # 2 ** 40000000 has no Double (the ArgumentError-limit names pass)
  fails "Integer#+ can be redefined" # Integer/Float answer the bridged ::Number operator methods, and the number/number fast path keeps calling the pristine ones
  fails "Integer#- bignum returns self minus the given Integer" # a bignum difference is not representable
  fails "Integer#/ bignum preservers sign correctly" # see the Integer#/ fixnum notes
  fails "Integer#/ bignum raises a ZeroDivisionError if other is zero and not a Float" # see the ZeroDivisionError note
  fails "Integer#/ bignum returns self divided by other" # see the Integer#/ fixnum notes
  fails "Integer#/ fixnum coerces fixnum and return self divided by other" # see the previous note
  fails "Integer#/ fixnum preservers sign correctly" # see the previous note
  fails "Integer#/ fixnum raises a ZeroDivisionError if the given argument is zero and not a Float" # CRuby's Integer / raises for a zero Integer divisor; Opal's Double division answers Infinity (div/divmod raise)
  fails "Integer#/ fixnum returns result the same class as the argument" # see the previous note
  fails "Integer#/ fixnum returns self divided by the given argument" # CRuby's Integer / answers floor division; Opal's / is plain Double division (div/divmod/% carry the floor semantics)
  fails "Integer#/ fixnum supports dividing negative numbers" # see the previous note
  fails "Integer#< bignum returns true if self is less than the given argument" # bignum_value(1) rounds to the same Double as bignum_value
  fails "Integer#<= bignum returns false if compares with near float" # @bignum and @bignum+0.0 are the same Double
  fails "Integer#<=> bignum returns -1 when self is -Infinity and other is negative" # other is a Bignum past the Double horizon and compares equal to -Infinity's magnitude ordering
  fails "Integer#<=> bignum returns 1 when self is Infinity and other is a Bignum" # see the -Infinity note
  fails "Integer#<=> bignum returns 1 when self is negative and other is -Infinity" # see the -Infinity note
  fails "Integer#<=> bignum with a Bignum when other is negative returns -1 when self is negative and other is larger" # bignum_value(1) rounds to the same Double as bignum_value
  fails "Integer#<=> bignum with a Bignum when other is negative returns 1 when self is negative and other is smaller" # see the previous note
  fails "Integer#<=> bignum with a Bignum when other is positive returns -1 when self is positive and other is larger" # see the previous note
  fails "Integer#<=> bignum with a Bignum when other is positive returns 1 when other is smaller" # see the previous note
  fails "Integer#<=> bignum with a Float does not lose precision for values that don't fit in a double" # bignum_value(1) and bignum_value.to_f are the same Double
  fails "Integer#<=> bignum with an Object returns -1 if the coerced value is larger" # the coerced bignum_value(10) pair carries the same Double on both sides
  fails "Integer#== bignum does not lose precision when comparing with a Float" # bignum_value(1) == bignum_value.to_f compares equal Doubles
  fails "Integer#== bignum returns true if self has the same value as the given argument" # the example compares bignum_value(10) with a Float past the Double horizon
  fails "Integer#> bignum returns true if self is greater than the given argument" # bignum_value(1) rounds to the same Double as bignum_value
  fails "Integer#>= bignum returns true if self is greater than or equal to other" # see the Integer#> bignum note
  fails "Integer#[] bignum returns the nth bit in the binary representation of self" # the nth bit of a value past 2**53 is read from rounded digits
  fails "Integer#[] bignum tries to convert the given argument to an Integer using #to_int" # the indexed value is a bignum past the Double horizon
  fails "Integer#^ bignum returns self bitwise EXCLUSIVE OR other when both operands are negative" # see the Integer#& bignum precision note
  fails "Integer#^ bignum returns self bitwise EXCLUSIVE OR other when one operand is negative" # see the Integer#& bignum precision note
  fails "Integer#allbits? handles negative values using two's complement notation" # the example's masks and receivers are bignums
  fails "Integer#allbits? returns true if and only if all the bits of the argument are set in the receiver" # see the previous note
  fails "Integer#anybits? returns true if and only if all the bits of the argument are set in the receiver" # see the previous note
  fails "Integer#bit_length bignum returns the position of the leftmost 0 bit of a negative number" # the 2**1000-scale receiver is stored as a rounded Double
  fails "Integer#bit_length bignum returns the position of the leftmost bit of a positive number" # see the previous note
  fails "Integer#ceildiv returns a quotient of division which is rounded up to the nearest integer" # the example's last two lines are (10**100-...) receivers
  fails "Integer#chr with an encoding argument raises RangeError if self is invalid as a codepoint in the specified encoding" # the non-UTF-8 codepoint RangeErrors need per-encoding decode tables the port does not carry (a NotImplementedError stub answers)
  fails "Integer#chr with an encoding argument returns a String encoding self interpreted as a codepoint in the CESU-8 encoding" # CESU-8 is not an Encoding the port registers
  fails "Integer#chr with an encoding argument returns a new String for each call" # a primitive String IS its literal, so .equal? cannot be falsy
  fails "Integer#chr without argument returns a new String for each call" # see the previous note
  fails "Integer#coerce bignum raises a TypeError when not passed a Fixnum or Bignum" # see the Symbol == String note
  fails "Integer#coerce fixnum raises a TypeError when given an Object that does not respond to #to_f" # the :test argument is a String under Symbol == String, and Kernel.Float answers ArgumentError like CRuby does for a String
  fails "Integer#coerce fixnum when given a Fixnum returns an array containing two Fixnums" # coerce answers the bridged ::Number as the class of both primitives
  fails "Integer#div bignum looses precision if passed Float argument" # the pin asks for a non-precision answer the Double model cannot carry
  fails "Integer#div bignum returns self divided by other" # a bignum quotient of 1e19-scale operands lands past 2**53
  fails "Integer#divmod bignum returns an Array containing quotient and modulus obtained from dividing self by the given argument" # bignum-valued operands round; the modulus's last digits are lost
  fails "Integer#divmod bignum with q = floor(x/y), a = q*b + r, returns [q,r] when a < 0, b < 0 and |a| < |b|" # bignum_value is the exact Double 2**64 but the modulus arithmetic lands past 2**53
  fails "Integer#divmod bignum with q = floor(x/y), a = q*b + r, returns [q,r] when a < 0, b > 0 and |a| < b" # see the previous note
  fails "Integer#divmod bignum with q = floor(x/y), a = q*b + r, returns [q,r] when a > 0, b < 0 and a < |b|" # see the previous note
  fails "Integer#divmod bignum with q = floor(x/y), a = q*b + r, returns [q,r] when a > 0, b < 0 and a > |b|" # see the previous note
  fails "Integer#eql? bignum returns false for a Float with the same numeric value" # a whole-valued Float primitive IS the Integer under the bridge (see the whole-valued note)
  fails "Integer#eql? bignum returns false for a Rational with the same numeric value" # the bignum pair rounds to one Double
  fails "Integer#eql? bignum returns false for a different Integer value" # bignum_value and bignum_value(1) are one Double
  fails "Integer#even? fixnum returns true for a Bignum when it is an even number" # bignum_value(1) is the even Double 2**64
  fails "Integer#fdiv performs floating-point division between self bignum and a bignum" # 10**400-scale literals become Infinity Doubles
  fails "Integer#fdiv rounds to the correct float for bignum denominators" # the subnormal result needs the bignum digits
  fails "Integer#fdiv rounds to the correct value for bignums" # see the previous note
  fails "Integer#nobits? returns true if and only if all no bits of the argument are set in the receiver" # see the previous note
  fails "Integer#odd? bignum returns false if self is even and negative" # bignum_value(1) is the even Double 2**64
  fails "Integer#odd? bignum returns true if self is odd and positive" # see the previous note
  fails "Integer#odd? fixnum returns true when self is an odd number" # the odd receiver is bignum_value(1), rounded to the even Double
  fails "Integer#pow one argument is passed bignum returns an Integer for large Bignum results exceeding the old limit" # see the Integer#** bignum note
  fails "Integer#pow one argument is passed fixnum can raise -1 to a bignum safely" # see the previous note
  fails "Integer#pow one argument is passed fixnum returns Float::INFINITY for 0 ** -1.0" # see the previous note
  fails "Integer#pow one argument is passed fixnum returns an Integer for results larger than the old 32MB limit" # see the Integer#** fixnum note
  fails "Integer#pow two arguments are passed ensures all arguments are integers" # Integer === 3.0 is true for the whole-valued Float arguments, so the TypeErrors cannot fire
  fails "Integer#remainder bignum returns the remainder of dividing self by other" # bignum_value(79) is exactly representable but the % walk lands past 2**53
  fails "Integer#size bignum returns the number of bytes required to hold the unsigned bignum data" # 256**n values past 2**53 round, so the byte count of the rounded value answers
  fails "Integer#zero? Integer#zero? overrides Numeric#zero?" # the method owner answers the bridged ::Number, not Integer
  fails "Integer#| bignum returns self bitwise OR other when both operands are negative" # see the Integer#& bignum precision note
  fails "Integer#| bignum returns self bitwise OR other when one operand is negative" # see the Integer#& bignum precision note
  fails "Integer.sqrt returns the integer square root of the argument" # Integer.sqrt(10**400) needs the exact 10**200 answer the Double model cannot carry
end
