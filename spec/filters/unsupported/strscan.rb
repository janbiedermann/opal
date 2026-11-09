# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "strscan" do
  fails "StringScanner#<< raises a TypeError if the given argument can't be converted to a String" # Expected TypeError but no exception was raised (#<StringScanner 0/11 @ "hello..."> was returned)
  fails "StringScanner#getch is multi-byte character sensitive" # Expected "\xA4" == "\xA4\xA2" to be truthy but was false
  fails "StringScanner#scan raises a TypeError if pattern isn't a Regexp nor String" # Expected TypeError but no exception was raised (nil was returned)
end
