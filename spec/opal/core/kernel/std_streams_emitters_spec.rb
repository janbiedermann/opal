# CRuby's Kernel emitter model (io.c rb_f_print/rb_f_puts/rb_f_putc/rb_p):
# Kernel#print never dispatches #print - the IO print algorithm always runs
# on $stdout and sends it #write; Kernel#puts/#putc split on *identity*
# (receiver === $stdout runs IO's own implementation, which drives #write);
# and a line with its newline goes out as one #write send unless #write
# takes exactly one argument (then separate sends, plus the
# "outdated interface" deprecation under $VERBOSE).
class StdoutEmitterWriter
  attr_reader :writes

  def initialize
    @writes = []
  end

  def write(*args)
    @writes << args
    nil
  end
end

class StdoutEmitterWriter1
  attr_reader :writes

  def initialize
    @writes = []
  end

  def write(string)
    @writes << string
    nil
  end
end

describe "Kernel#print on a replaced $stdout" do
  before :each do
    @stdout = $stdout
  end

  after :each do
    $stdout = @stdout
    suppress_warning do
      $, = nil
      $\ = nil
      $_ = nil
    end
  end

  it "sends #write once per object and never dispatches the object's own #print" do
    w = StdoutEmitterWriter.new
    def w.print(*args)
      raise "the own #print must not be reached"
    end
    $stdout = w
    print("a", "b").should == nil
    w.writes.should == [["a"], ["b"]]
  end

  it "sends the field separator $, as its own #write between objects" do
    w = StdoutEmitterWriter.new
    suppress_warning { $, = "," }
    $stdout = w
    suppress_warning { print "a", "b" }
    w.writes.should == [["a"], [","], ["b"]]
  end

  it "sends the record separator $\ as one trailing #write" do
    w = StdoutEmitterWriter.new
    suppress_warning { $\ = "!" }
    $stdout = w
    suppress_warning { print "a" }
    w.writes.should == [["a"], ["!"]]
  end

  it "writes $_ when given no arguments" do
    w = StdoutEmitterWriter.new
    $_ = "dollar-underlined"
    $stdout = w
    print
    w.writes.should == [["dollar-underlined"]]
  end
end

describe "Kernel#puts on a replaced $stdout" do
  before :each do
    @stdout = $stdout
    @separator = $/
    @deprecated = Warning[:deprecated]
  end

  after :each do
    $stdout = @stdout
    suppress_warning { $/ = @separator }
    Warning[:deprecated] = @deprecated
  end

  it "dispatches #puts to the object, so an own #puts wins the forward" do
    w = StdoutEmitterWriter.new
    def w.puts(*args)
      ScratchPad.record [:own_puts, args]
    end
    $stdout = w
    ScratchPad.record []
    puts "x"
    ScratchPad.recorded.should == [:own_puts, ["x"]]
  end

  it "writes a line and its newline as one #write send when #write takes several arguments" do
    w = StdoutEmitterWriter.new
    $stdout = w
    puts "x"
    w.writes.should == [["x", "\n"]]
  end

  it "splits the line and the newline into separate #write sends for a one-argument #write" do
    w = StdoutEmitterWriter1.new
    $stdout = w
    Warning[:deprecated] = false
    puts "x"
    w.writes.should == ["x", "\n"]
  end

  it "warns about the one-argument #write interface under $VERBOSE and the :deprecated category" do
    w = StdoutEmitterWriter1.new
    $stdout = w
    Warning[:deprecated] = true
    verbose = $VERBOSE
    warned = []
    original_warn = Warning.method(:warn)
    Warning.define_singleton_method(:warn) { |message| warned << message }
    begin
      $VERBOSE = true
      puts "x"
    ensure
      $VERBOSE = verbose
      Warning.define_singleton_method(:warn, original_warn)
    end
    warned.should == ["StdoutEmitterWriter1#write is outdated interface which accepts just one argument\n"]
  end

  it "stays quiet about the one-argument interface without $VERBOSE" do
    w = StdoutEmitterWriter1.new
    $stdout = w
    Warning[:deprecated] = true
    verbose = $VERBOSE
    warned = []
    original_warn = Warning.method(:warn)
    Warning.define_singleton_method(:warn) { |message| warned << message }
    begin
      $VERBOSE = nil
      puts "x"
    ensure
      $VERBOSE = verbose
      Warning.define_singleton_method(:warn, original_warn)
    end
    warned.should == []
  end

  it "appends the plain newline, not the $/ record separator" do
    w = StdoutEmitterWriter.new
    suppress_warning { $/ = "|" }
    $stdout = w
    puts "sep"
    w.writes.should == [["sep", "\n"]]
  end
end

describe "Kernel#p and Kernel#putc on a replaced $stdout" do
  before :each do
    @stdout = $stdout
  end

  after :each do
    $stdout = @stdout
  end

  it "Kernel#p sends #write the inspect and the newline in one send" do
    w = StdoutEmitterWriter.new
    $stdout = w
    p(3).should == 3
    w.writes.should == [["3", "\n"]]
  end

  it "Kernel#p splits into two #write sends for a one-argument #write" do
    w = StdoutEmitterWriter1.new
    $stdout = w
    p 3
    w.writes.should == ["3", "\n"]
  end

  it "Kernel#p answers the array of its arguments when given several" do
    w = StdoutEmitterWriter.new
    $stdout = w
    p(3, 4).should == [3, 4]
    w.writes.should == [["3", "\n"], ["4", "\n"]]
  end

  it "Kernel#putc sends #write the character and answers the argument" do
    w = StdoutEmitterWriter.new
    $stdout = w
    putc(65).should == 65
    w.writes.should == [["A"]]
  end
end
