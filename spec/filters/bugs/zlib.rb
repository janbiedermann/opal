# NOTE: run npm run format-filters after changing this file
opal_filter "Zlib" do
  fails "Zlib.adler32 calculates Adler checksum for string" # (2**64).to_s answers 18446744073709552000: an Integer above 2^53 is a float
  fails "Zlib.crc32 calculates CRC checksum for string" # (2**64).to_s answers 18446744073709552000: an Integer above 2^53 is a float
  fails "Zlib::Deflate#deflate without break deflates chunked data with final chunk" # the before :each builds the expected String with String#<<: Opal mutable-String model gap
  fails "Zlib::Deflate#deflate without break deflates chunked data without errors" # the before :each builds the expected String with String#<<: Opal mutable-String model gap
  fails "Zlib::Deflate#deflate without break deflates chunked data" # the before :each builds the expected String with String#<<: Opal mutable-String model gap
  fails "Zlib::Deflate#params changes the deflate parameters" # the spec mutates a String with slice!, Opal's mutable-String model gap (params itself works: a level change round-trips)
  fails "Zlib::Deflate#set_dictionary sets the dictionary" # node:zlib has no deflateSetDictionary: a compressed stream built on a preset dictionary cannot be steered here (the Inflate side works through the JS engine)
  fails "Zlib::Deflate.deflate deflates chunked data" # the example accumulates the chunks with String#<< into a +'' receiver: Opal mutable-String model gap (String#<< is a NotImplementedError stub)
  fails "Zlib::Inflate#inflate works in pass-through mode, once finished" # the example accumulates the chunks with String#<<: Opal mutable-String model gap
  fails "Zlib::Inflate.inflate properly handles data in chunks" # the example accumulates the chunks with String#<<: Opal mutable-String model gap
  fails "Zlib::Inflate.inflate properly handles excessive data, byte-by-byte" # the example accumulates the chunks with String#<<: Opal mutable-String model gap
  fails "Zlib::Inflate.inflate properly handles excessive data, in one go" # the example accumulates the chunks with String#<<: Opal mutable-String model gap
  fails "Zlib::Inflate.inflate properly handles incomplete data" # the example accumulates the chunks with String#<<: Opal mutable-String model gap
end
