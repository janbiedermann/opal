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
  fails "IO#puts calls :to_ary before writing non-string objects" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts calls :to_ary before writing non-string objects, regardless of it being implemented in the receiver" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts calls :to_s before writing non-string objects that don't respond to :to_ary" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts does not write a newline after objects that end in newlines" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts flattens a nested array before writing it" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts ignores the $/ separator global" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts returns general object info if :to_s does not return a string" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts writes [...] for a recursive array arg" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts writes a newline after objects that do not end in newlines" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts writes each arg if given several" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts writes empty string with a newline when given nil as an arg" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts writes empty string with a newline when given nil as multiple args" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#puts writes just a newline when given no args" # the example captures the writes into mspec's ScratchPad through String#<< (spec/mspec harness): Opal's mutable-String model gap
  fails "IO#pwrite raises IOError when file is closed" # String#<< unsupported (spec harness)
  fails "IO#pwrite raises a Errno::EINVAL if the offset is invalid" # node fs answers no error for a negative position where Linux would give EINVAL
  fails "IO#pwrite raises a NoMethodError if object does not respond to #to_s" # String#<< unsupported (spec harness)
end
