# NOTE: run npm run format-filters after changing this file
opal_filter "StringIO" do
  fails "StringIO#printf formatting integer formats d works well with large numbers" # Expected "1234567890987654400" == "1234567890987654321" to be truthy but was false
  fails "StringIO#printf formatting integer formats i works well with large numbers" # Expected "1234567890987654400" == "1234567890987654321" to be truthy but was false
  fails "StringIO#printf formatting integer formats u works well with large numbers" # Expected "1234567890987654400" == "1234567890987654321" to be truthy but was false
  fails "StringIO#printf formatting other formats c raises TypeError if converting to String with to_str returns non-String" # Expected TypeError(/can't convert BasicObject into String/) but no exception was raised ("f" was returned)
  fails "StringIO#putc when passed [String] handles concurrent writes correctly" # NotImplementedError: Thread creation not available
  fails "StringIO#puts when passed 1 or more objects handles concurrent writes correctly" # NotImplementedError: Thread creation not available
  fails "StringIO#syswrite when passed [String] handles concurrent writes correctly" # NotImplementedError: Thread creation not available
  fails "StringIO#write when passed [String] handles concurrent writes correctly" # NotImplementedError: Thread creation not available
  fails "StringIO#write_nonblock when passed [String] handles concurrent writes correctly" # NotImplementedError: Thread creation not available
end
