# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "Coverage" do
  fails "Coverage.result returns the correct results when eval coverage is enabled" # Expected false == true to be truthy but was false
  fails "Coverage.start can measure coverage within eval" # ArgumentError: coverage measurement for eval is not supported
  fails "Coverage.supported? raise TypeError if argument is not Symbol" # Expected TypeError (wrong argument type String (expected Symbol)) but no exception was raised (true was returned)
end
