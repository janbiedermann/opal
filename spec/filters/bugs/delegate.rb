# NOTE: run npm run format-filters after changing this file
opal_filter "Delegate" do
  fails "Delegator#!= is delegated in general" # Exception: Maximum call stack size exceeded
  fails "Delegator#== is delegated in general" # Exception: Maximum call stack size exceeded
  fails "SimpleDelegator can be marshalled" # Exception: Maximum call stack size exceeded (the same equal?/== recursion, reached from the == after the dump/load round trip)
end
