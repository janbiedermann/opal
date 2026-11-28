# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Integer" do
  fails "Integer#& fixnum returns self bitwise AND other" # the example ANDs 0xffff with a bignum - JS bitwise operators truncate to int32, so the masked answer is 0
  fails "Integer#== bignum returns the result of 'other == self' as a boolean" # the mock's #== sequence is counted exactly(2) times; Opal's == sends it a different number of times
end
