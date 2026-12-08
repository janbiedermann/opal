# NOTE: run npm run format-filters after changing this file
opal_filter "BigDecimal" do
  fails "BigDecimal#to_f properly handles special values" # to_f(0).to_s == "0.0": whole-valued Float primitives share the Integer rendering (Opal's number model)
  fails "Core extension by bigdecimal Integer#coerce produces Floats" # the values answer [3.4, 3.0]; 3.0.class answers Number: whole-valued Float primitives cannot report the Float class
  fails "Core extension by bigdecimal Rational#coerce returns the passed argument, self as Float, when given a Float" # 1.0 IS 1 for Opal's primitives: coerce(1.0) cannot answer a Float pair while coerce(10) must answer a Rational pair (corelib Rational#coerce)
  fails "Kernel#BigDecimal BigDecimal(Rational) with bigger-than-double numerator" # the literal 99999999999999999999 parses to the Double 1e20 and /100r reduces it to 1e18/1: no Integer above 2**64 exists to carry the numerator
end
