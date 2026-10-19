describe "Kernel#` byte fidelity" do
  # The child's bytes must survive the popen seam untouched: bytes that
  # are valid in the default external encoding decode as characters,
  # the rest stay one character per byte, labelled with that encoding
  # (the shape io/buffer.rb's decode_buffer gives IO).

  it "keeps invalid output bytes one character per byte" do
    out = `printf '\\302 hi'`
    out.bytes.should == [194, 32, 104, 105]
    out.b.bytes.should == [194, 32, 104, 105]
    out.encoding.should == Encoding::UTF_8
  end

  it "decodes valid UTF-8 output to characters" do
    out = `printf 'caf\\303\\251'`
    out.should == "caf\u00E9"
    out.bytes.should == [99, 97, 102, 195, 169]
  end

  it "keeps a \\x escape of a backtick literal to its byte" do
    # Compile-side: the parser's unescaped value replaced the invalid
    # \xC2 byte with U+FFFD, so the command literal must come from the
    # raw source as a BINARY piece.
    cmd = "echo \"testing\xC2 a non UTF-8 string\""
    (`#{cmd}`).b.should == "testing\xC2 a non UTF-8 string\n".b
  end

  it "keeps IO.popen read byte-faithful for the same bytes" do
    out = IO.popen("printf '\\302 hi'", "r", &:read)
    out.bytes.should == [194, 32, 104, 105]
  end
end
