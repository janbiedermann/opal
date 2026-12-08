# NOTE: run npm run format-filters after changing this file
opal_filter "Zlib" do
  fails "Zlib.adler32 calculates Adler checksum for string" # (2**64).to_s answers 18446744073709552000: an Integer above 2^53 is a float
  fails "Zlib.crc32 calculates CRC checksum for string" # (2**64).to_s answers 18446744073709552000: an Integer above 2^53 is a float
  fails "Zlib::Deflate#params changes the deflate parameters" # the spec mutates a String with slice!, Opal's mutable-String model gap (params itself works: a level change round-trips)
  fails "Zlib::Deflate#set_dictionary sets the dictionary" # node:zlib has no deflateSetDictionary: a compressed stream built on a preset dictionary cannot be steered here (the Inflate side works through the JS engine)
end
