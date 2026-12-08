# NOTE: run npm run format-filters after changing this file
opal_filter "IO" do
  fails "IO#advise raises a TypeError if advise is not a Symbol" # Symbol is String, so no implementation can tell "normal" from :normal and raise
  fails "IO#close raises an IOError with a clear message" # the before block needs a Thread to close the stream from another thread; the message names that thread
  fails "IO#each_codepoint raises an error if reading invalid sequence" # the buffered read does not validate bytes against the external encoding
  fails "IO#each_codepoint raises an exception at incomplete character before EOF when conversion takes place" # no conversion/validation machinery behind the external/internal encoding pair
  fails "IO#each_line when passed chomp raises exception when options passed as Hash" # Opal delivers a curly trailing Hash through the same slot as a positional one, so the TypeError is unreachable
  fails "IO#gets read limit bytes and extra bytes with maximum of 16" # CRuby extends the limit by up to 16 bytes to complete a split character; the buffered gets cuts at the limit
  fails "IO#gets when passed chomp raises exception when options passed as Hash" # keyword/positional-Hash slots are one slot under Opal
  fails "IO#gets with an arbitrary String separator that consists of multiple bytes should match the separator even if the buffer is filled over successive reads" # the buffered read keeps no separator-length lookahead across refills
  fails "IO#initialize accepts options as keyword arguments" # the curly-brace Hash arrives positionally, so the given 3 positional-Hash arity error is unreachable
  fails "IO#nonblock? returns true for socket by default" # CRuby's sockets are nonblocking by default; Opal's socket layer has no nonblock flag model
  fails "IO#pid returns the ID of a process associated with stream" # the popen child is spawnSynced lazily on first read/close, so no pid exists at IO.popen time
  fails "IO#pread accepts a length, an offset, and an output buffer" # filling a caller-supplied String buffer needs mutable String#slice!-style writes
  fails "IO#read raises IOError when stream is closed by another thread" # NotImplementedError: no Thread model
  fails "IO#read with a Fiber scheduler that implements io_read reads the whole file through the scheduler" # NameError: uninitialized constant Fiber (no Fiber scheduler model)
  fails "IO#readline when passed chomp raises exception when options passed as Hash" # keyword/positional-Hash slots are one slot under Opal
  fails "IO#readlines when passed chomp raises exception when options passed as Hash" # keyword/positional-Hash slots are one slot under Opal
  fails "IO#reopen with a String affects exec/system/fork performed after it" # Kernel#exec has no node shim (NotImplementedError), so the fixture child dies before the fd-level checks
  fails "IO#set_encoding raises ArgumentError when newline decorator has invalid value" # Symbol is String, and CRuby's message names a Symbol without quotes but a String with them
  fails "IO#set_encoding saves encoding options passed as a hash in the last argument" # the positional options Hash is delivered through the keyword slot
  fails "IO#set_encoding_by_bom returns UTF-16LE if UTF-32LE BOM sequence is incomplete" # the BOM scan needs raw multi-byte re-interpretation the UTF-8-backed strings do not allow
  fails "IO#set_encoding_by_bom returns the result encoding if found BOM UTF_16BE sequence" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO#set_encoding_by_bom returns the result encoding if found BOM UTF_16LE sequence" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO#set_encoding_by_bom returns the result encoding if found BOM UTF_32BE sequence" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO#set_encoding_by_bom returns the result encoding if found BOM UTF_32LE sequence" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO#ungetbyte never raises RangeError" # the spec's 64-bit literal is rounded to a double at parse (the 2**53 class), so the byte the re-read sees differs from CRuby's
  fails "IO#ungetc interprets the codepoint in the external encoding" # a codepoint pushes through String#chr, which cannot encode non-UTF-8 external encodings' single bytes
  fails "IO#write on STDOUT raises SignalException SIGPIPE if the stream is closed instead of Errno::EPIPE like other IOs" # the popen child is spawnSynced as a whole, so closing the read end cannot signal it PIPE
  fails "IO#write on a file does not modify the passed argument" # the UTF-8 to IBM437 conversion has no code-page converter in the encoding layer
  fails "IO#write with Fiber scheduler lets another fiber write to the IO while one waits for it to become writable" # no Fiber model (same before block as the sibling name)
  fails "IO#write with Fiber scheduler waits for the IO to become writable through the scheduler" # no Fiber model (the before block fills the 64KB emulated pipe and stops at :wait_writable)
  fails "IO.binwrite accepts options as a keyword argument" # the curly-brace Hash arrives positionally, so the given 4 positional-Hash arity error is unreachable
  fails "IO.copy_stream given length calls #read/#readpartial with remaining bytes count" # the spec's buffer-filling mock needs String#slice!, unsupported on mutable Strings
  fails "IO.copy_stream with a destination that does partial reads calls #write repeatedly on the destination Object" # NotImplementedError: no Thread model
  fails "IO.for_fd accepts options as keyword arguments" # the curly-brace Hash arrives positionally, so the given 3 positional-Hash arity error is unreachable
  fails "IO.foreach when passed name, object when the object is an options Hash raises TypeError exception" # Opal delivers the mock through the keyword slot, where no TypeError is raised
  fails "IO.foreach when passed name, object, object when the second object is an options Hash raises TypeError exception" # Opal delivers the mock through the keyword slot, where no TypeError is raised
  fails "IO.new accepts options as keyword arguments" # the curly-brace Hash arrives positionally, so the given 3 positional-Hash arity error is unreachable
  fails "IO.open accepts options as keyword arguments" # the curly-brace Hash arrives positionally, so the given 3 positional-Hash arity error is unreachable
  fails "IO.popen does not throw an exception if child exited and has been waited for" # the child exists only after the deferred run, so Process.kill before it answers ESRCH
  fails "IO.popen starts returns a forked process if the command is -" # popen with fork '-' is not available
  fails "IO.popen with a leading Array argument accepts a trailing Hash of Process.exec options" # exe/ruby reports the missing script as the CRuby-style No such file error, not a LoadError, so the child's answer does not match /LoadError/
  fails "IO.popen with a leading Array argument accepts an IO mode argument following the Array" # exe/ruby reports the missing script as the CRuby-style No such file error, not a LoadError
  fails "IO.read accepts options as keyword arguments" # the curly-brace Hash arrives positionally, so the arity error CRuby raises is unreachable
  fails "IO.read with BOM reads a file with a utf-16be bom" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO.read with BOM reads a file with a utf-16le bom" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO.read with BOM reads a file with a utf-32be bom" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO.read with BOM reads a file with a utf-32le bom" # no UTF-16/32 decoding of stream content behind the BOM
  fails "IO.readlines when passed name, object when the object is an options Hash raises TypeError exception" # Opal delivers the mock through the keyword slot, where no TypeError is raised
  fails "IO.readlines when passed name, object, object when the second object is an options Hash raises TypeError exception" # Opal delivers the mock through the keyword slot, where no TypeError is raised
  fails "IO.select blocks for duration of timeout and returns nil if there are no objects ready for I/O" # IO.select (select(2)) is not ported
  fails "IO.select invokes to_io on supplied objects that are not IO and returns the supplied objects" # IO.select (select(2)) is not ported
  fails "IO.select leaves out IO objects for which there is no I/O ready" # IO.select (select(2)) is not ported
  fails "IO.select raises TypeError if supplied objects are not IO" # IO.select raises NotImplementedError before the argument checks
  fails "IO.select raises TypeError if the first three arguments are not Arrays" # IO.select raises NotImplementedError before the argument checks
  fails "IO.select raises a TypeError if the specified timeout value is not Numeric" # IO.select raises NotImplementedError before the argument checks
  fails "IO.select raises an ArgumentError when passed a negative timeout" # IO.select raises NotImplementedError before the argument checks
  fails "IO.select raises an ArgumentError when passed negative infinity as timeout" # IO.select raises NotImplementedError before the argument checks
  fails "IO.select raises an RangeError when passed NaN as timeout" # IO.select raises NotImplementedError before the argument checks
  fails "IO.select returns immediately all objects that are ready for I/O when timeout is 0" # IO.select (select(2)) is not ported
  fails "IO.select returns nil after timeout if there are no objects ready for I/O" # IO.select (select(2)) is not ported
  fails "IO.select returns supplied objects correctly when monitoring the same object in different arrays" # IO.select (select(2)) is not ported
  fails "IO.select returns supplied objects when they are ready for I/O" # IO.select (select(2)) is not ported
  fails "IO.select returns the available descriptors when the file descriptor is in both read and error arrays" # IO.select (select(2)) is not ported
  fails "IO.select returns the available descriptors when the file descriptor is in both read and write arrays" # IO.select (select(2)) is not ported
  fails "IO.select returns the available descriptors when the file descriptor is in both write and error arrays" # IO.select (select(2)) is not ported
  fails "IO.select returns the pipe read end in read set if the pipe write end is closed concurrently" # IO.select (select(2)) is not ported, and no Thread model to close concurrently
  fails "IO.select when passed Float::INFINITY for timeout sleeps forever and sets the thread status to 'sleep'" # IO.select (select(2)) is not ported, and no Thread model for the status probe
  fails "IO.select when passed nil for timeout sleeps forever and sets the thread status to 'sleep'" # IO.select (select(2)) is not ported, and no Thread model for the status probe
  fails "IO.write accepts options as a keyword argument" # the curly-brace Hash arrives positionally, so the given 4 positional-Hash arity error is unreachable
end
