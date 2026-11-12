describe "String#bytesplice" do
  # Opal Strings are immutable, so bytesplice answers the spliced string
  # instead of mutating the receiver; these examples pin the value, byte
  # offset and encoding semantics the ruby/spec family checks besides
  # mutation and frozen-literal receivers.

  it "answers the spliced string and leaves the receiver alone" do
    s = "hello"
    s.bytesplice(2, 1, "xxx").should == "hexxxlo"
    s.bytesplice(2, 1, "xxx", 1, 2).should == "hexxlo"
    s.should == "hello"
  end

  it "inserts at the edges with a zero length" do
    "hello".bytesplice(-5, 0, "xxx").should == "xxxhello"
    "hello".bytesplice(0, 0, "xxx").should == "xxxhello"
    "hello".bytesplice(5, 0, "xxx").should == "helloxxx"
  end

  it "replaces whole regions and clamps the end" do
    "hello".bytesplice(0, 5, "xxx").should == "xxx"
    "hello".bytesplice(0, 6, "xxx").should == "xxx"
    "hello".bytesplice(0..-1, "xxx").should == "xxx"
    "hello".bytesplice(0...6, "xxx").should == "xxx"
  end

  it "replaces on an empty string" do
    "".bytesplice(0, 0, "").should == ""
    "".bytesplice(0, 0, "xxx").should == "xxx"
  end

  it "takes the other string through its index/length or range" do
    "hello".bytesplice(1, 2, "HELLO", 0, 1).should == "hHlo"
    "hello".bytesplice(1, 2, "HELLO", 0, 6).should == "hHELLOlo"
    "hello".bytesplice(1..2, "HELLO", 0..1).should == "hHElo"
    "hello".bytesplice(1..2, "HELLO", 0..-1).should == "hHELLOlo"
  end

  it "answers CRuby's IndexError and RangeError messages" do
    -> { "hello".bytesplice(-6, 0, "xxx") }.should raise_error(IndexError, "index -6 out of string")
    -> { "hello".bytesplice(6, 0, "xxx") }.should raise_error(IndexError, "index 6 out of string")
    -> { "abc".bytesplice(0, -2, "") }.should raise_error(IndexError, "negative length -2")
    -> { "hello".bytesplice(2, 1, "HELLO", -6, 0) }.should raise_error(IndexError, "index -6 out of string")
    -> { "hello".bytesplice(-6...-6, "xxx") }.should raise_error(RangeError, "-6...-6 out of range")
    -> { "hello".bytesplice(-8..1, "xxx") }.should raise_error(RangeError, "-8..1 out of range")
  end

  it "answers CRuby's arity and conversion messages" do
    -> { "hello".bytesplice(0, 1, "xxx", 0) }.should raise_error(ArgumentError,
      "wrong number of arguments (given 4, expected 2, 3, or 5)")
    -> { "hello".bytesplice }.should raise_error(ArgumentError,
      "wrong number of arguments (given 0, expected 2..5)")
    -> { "hello".bytesplice(0, "xxx") }.should raise_error(TypeError,
      "wrong argument type Integer (expected Range)")
    -> { "hello".bytesplice(0, 1, nil) }.should raise_error(TypeError,
      "no implicit conversion of nil into String")
  end

  it "answers FrozenError for a frozen boxed receiver" do
    s = +"hello"
    s.freeze
    -> { s.bytesplice(2, 1, "xxx") }.should raise_error(FrozenError,
      "can't modify frozen String: \"hello\"")
  end

  it "replaces multibyte regions at byte offsets" do
    "こんにちは".bytesplice(-15, 0, "xxx").should == "xxxこんにちは"
    "こんにちは".bytesplice(3, 3, "はは").should == "こははにちは"
    "こんにちは".bytesplice(0..2, "こんにちは", 3..8).should == "んにんにちは"
    "こんにちは".bytesplice(0...-100, "xxx").should == "xxxこんにちは"
  end

  it "checks the character boundaries begin first and end after" do
    -> { "こんにちは".bytesplice(1, 0, "xxx") }.should raise_error(IndexError,
      "offset 1 does not land on character boundary")
    -> { "こんにちは".bytesplice(0, 2, "xxx") }.should raise_error(IndexError,
      "offset 2 does not land on character boundary")
    -> { "こんにちは".bytesplice(-4..-1, "x") }.should raise_error(IndexError,
      "offset 11 does not land on character boundary")
    -> { "こんにちは".bytesplice(-3..-2, "x") }.should raise_error(IndexError,
      "offset 14 does not land on character boundary")
  end

  it "keeps the receiver's tag unless the piece brings the non-ASCII bytes" do
    result = "xxxxxx".dup.force_encoding(Encoding::US_ASCII).bytesplice(0, 3, "こんにちは")
    result.should == "こんにちはxxx"
    result.encoding.should == Encoding::UTF_8

    result = "ab".b.bytesplice(1, 1, "é")
    result.should == "aé"
    result.encoding.should == Encoding::UTF_8

    result = "ab".bytesplice(1, 1, "x".dup.force_encoding(Encoding::US_ASCII))
    result.encoding.should == Encoding::UTF_8
  end

  it "answers CompatibilityError when both sides hold non-ASCII bytes" do
    -> { "\xff".b.bytesplice(1, 0, "é") }.should raise_error(Encoding::CompatibilityError,
      "incompatible character encodings: BINARY (ASCII-8BIT) and UTF-8")
  end
end

describe "String#append_as_bytes" do
  # The method answers the appended string rather than mutating (Opal
  # Strings are immutable); the tag never changes, integers give their
  # least significant byte, and no encoding conversion runs.

  it "appends strings as their bytes and integers as their low byte" do
    str = "hello".b
    result = str.append_as_bytes("\xE2\x82", 12, 43, "\xAC")
    result.bytes.should == [104, 101, 108, 108, 111, 0xE2, 0x82, 12, 43, 0xAC]
    result.encoding.should == Encoding::BINARY
    str.should == "hello"
  end

  it "truncates integers to the least significant byte" do
    "".append_as_bytes(0x131, 0x232, 0x333).should == "123"
  end

  it "wraps negative integers" do
    "".b.append_as_bytes(-1, -256).bytes.should == [255, 0]
  end

  it "never changes the receiver encoding" do
    result = "ab".dup.force_encoding(Encoding::US_ASCII).append_as_bytes("é")
    result.bytes.should == [97, 98, 0xC3, 0xA9]
    result.encoding.should == Encoding::US_ASCII
  end

  it "appends nothing for no arguments" do
    "abc".append_as_bytes.should == "abc"
  end

  it "answers FrozenError for a frozen boxed receiver" do
    s = +"hello"
    s.freeze
    -> { s.append_as_bytes("\xE2\x82") }.should raise_error(FrozenError,
      "can't modify frozen String: \"hello\"")
  end

  it "rejects arguments that are neither String nor Integer" do
    -> { "ab".append_as_bytes(Object.new) }.should raise_error(TypeError,
      "wrong argument type Object (expected String or Integer)")
  end
end
