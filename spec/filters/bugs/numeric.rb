# NOTE: run npm run format-filters after changing this file
opal_filter "Numeric" do
  fails "Numeric#clone raises ArgumentError if passed freeze: false" # Expected ArgumentError (/can't unfreeze/) but no exception was raised (1 was returned)
  fails "Numeric#quo raises a ZeroDivisionError if the given argument is zero and not a Float" # 1.quo(0) (ZeroDivisionError) and 1.quo(0.0) (Infinity, the next example) are the same primitive under the whole-valued Float bridge
  fails "Numeric#singleton_method_added raises a TypeError when trying to define a singleton method on a Numeric" # Expected TypeError but no exception was raised ("test" was returned)
end
