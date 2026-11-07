# NOTE: run npm run format-filters after changing this file
opal_unsupported_filter "IO out_string buffers" do
  fails "IO#pread clears the buffer if end-of-file is reached" # out_string buffer unsupported
  fails "IO#pread converts a buffer to String using to_str" # out_string buffer writes: mutable Strings unsupported
  fails "IO#pread does not modify the buffer if a read error (other than EOF) occurs" # out_string buffer unsupported
  fails "IO#pread does not reset the buffer when reading with maxlen = 0" # out_string buffer unsupported
  fails "IO#pread grows the buffer in case of more bytes read" # out_string buffer unsupported
  fails "IO#pread preserves the encoding of the given buffer" # out_string buffer unsupported
  fails "IO#pread raised Errno::EINVAL for negative values of offset" # String#<< unsupported (spec harness)
  fails "IO#pread raises ArgumentError for negative values of maxlen" # String#<< unsupported (spec harness)
  fails "IO#pread raises TypeError if the buffer is not a String and cannot be coerced into String" # String#<< unsupported
  fails "IO#pread returns a buffer for maxlen = 0 when buffer specified" # out_string buffer unsupported
  fails "IO#pread shrinks the buffer in case of less bytes read" # out_string buffer unsupported
  fails "IO#pwrite raises IOError when file is closed" # String#<< unsupported (spec harness)
  fails "IO#pwrite raises a Errno::EINVAL if the offset is invalid" # node fs answers no error for a negative position where Linux would give EINVAL
  fails "IO#pwrite raises a NoMethodError if object does not respond to #to_s" # String#<< unsupported (spec harness)
end
