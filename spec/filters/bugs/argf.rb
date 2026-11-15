# NOTE: run npm run format-filters after changing this file
opal_filter "ARGF" do
  fails "ARGF.fileno returns the current file number on each file" # JS numbers answer class Number, not Integer
  fails "ARGF.getc reads each char of files" # the mock recorder formats through String#<< (unsupported)
  fails "ARGF.gets modifies and backups two files when in place edit mode is on" # exe/ruby does not parse -i yet
  fails "ARGF.gets modifies the files when in place edit mode is on" # exe/ruby does not parse -i yet
  fails "ARGF.gets when reading $stdin and $stdin is not an IO raises NoMethodError when $stdin has no public gets" # Kernel methods are public: file.gets finds Kernel#gets, which recurses through $stdin.gets (visibility model gap)
  fails "ARGF.read clears output buffer before appending to it" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.read treats second argument as an output buffer" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.read_nonblock clears output buffer before appending to it" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.read_nonblock treats second argument as an output buffer" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.read_nonblock with STDIN raises IO::EAGAINWaitReadable when empty" # no nonblocking fd seam: node reads fds synchronously
  fails "ARGF.read_nonblock with STDIN returns :wait_readable when the :exception is set to false" # node reads fds synchronously, a read never reports wait_readable
  fails "ARGF.readline modifies and backups two files when in place edit mode is on" # exe/ruby does not parse -i yet
  fails "ARGF.readline modifies the files when in place edit mode is on" # exe/ruby does not parse -i yet
  fails "ARGF.readline when reading $stdin and $stdin is not an IO raises NoMethodError when $stdin has no public readline" # Kernel methods are public: file.readline finds Kernel#readline, which recurses through $stdin.readline (visibility model gap)
  fails "ARGF.readlines when reading $stdin and $stdin is not an IO raises NoMethodError when $stdin has no public readlines" # Kernel methods are public: file.readlines finds Kernel#readlines, which recurses through $stdin.readlines (visibility model gap)
  fails "ARGF.readpartial clears output buffer before appending to it" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.readpartial clears output buffer even if EOFError is raised because @argf is at end" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.readpartial treats second argument as an output buffer" # no mutable Strings: the out_string buffer model gap
  fails "ARGF.to_i returns the current file number on each file" # JS numbers answer class Number, not Integer
end
