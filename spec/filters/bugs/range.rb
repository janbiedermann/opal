# NOTE: run npm run format-filters after changing this file
opal_filter "Range" do
  fails "Range#bsearch with Float values with a block returning negative, zero, positive numbers returns a boundary element if appropriate" # Expected nil == 2.9999999999999996
  fails "Range#bsearch with Float values with a block returning true or false returns a boundary element if appropriate" # same
  fails "Range#eql? returns false if the endpoints are not eql?" # (0..1).eql?(0..1.0): 1.0 IS 1 in JS
  fails "Range#step with inclusive end and String values raises a TypeError when passed a Float step" # step(2.0) is JS 2: CRuby rejects any non-Fixnum step for Strings
  fails "Range#to_s can show beginless ranges" # (...1.0).to_s == "...1.0": an integral-valued Float renders as an Integer
  fails "Range#to_s can show endless ranges" # (1.0...).to_s == "1.0...": same
  fails_badly "Range#step with an endless range and String values raises a TypeError when passed a Float step" # same 2.0 == 2 gap; the walk yields forever instead of raising
end
