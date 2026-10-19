# Ruby 4.1's `&nil` parameter: the definition accepts no block at all.
# The ruby/spec pins (language/method_spec.rb, core/{method,proc}/parameters_spec.rb)
# only register under RUBY_VERSION 4.1, so these cover the compiler and runtime
# behavior at every version. The arity check is the -A one mspec compiles with.
class NoBlockParameterSpecs
  def self.with_block(&blk)
    blk.call
  end

  def no_block(&nil)
  end

  def one_arg(x, &nil)
    x
  end

  def yielding(&nil)
    yield
  end

  def probe_block_given(&nil)
    block_given?
  end
end

describe 'Method#def with &nil' do
  it 'answers nil and runs the body when no block is passed' do
    o = NoBlockParameterSpecs.new
    o.no_block.should == nil
    o.one_arg(5).should == 5
  end

  it 'accepts an explicit &nil block-pass' do
    NoBlockParameterSpecs.new.no_block(&nil).should == nil
  end

  it 'raises ArgumentError when a block is passed' do
    o = NoBlockParameterSpecs.new
    -> { o.one_arg(1) {} }.should raise_error(ArgumentError, 'no block accepted')
    -> { o.no_block(&proc {}) }.should raise_error(ArgumentError, 'no block accepted')
    -> { o.yielding(&method(:puts)) }.should raise_error(ArgumentError, 'no block accepted')
  end

  it 'checks arity before the block' do
    -> { NoBlockParameterSpecs.new.no_block(1, &proc {}) }.should raise_error(ArgumentError)
  end

  it 'does not keep the refused block for the next call' do
    o = NoBlockParameterSpecs.new
    -> { o.no_block(&proc {}) }.should raise_error(ArgumentError)
    o.no_block.should == nil
  end

  it 'leaves block_given? false and yield raising LocalJumpError' do
    o = NoBlockParameterSpecs.new
    o.probe_block_given.should == false
    -> { o.yielding }.should raise_error(LocalJumpError)
  end

  it 'reports [[:noblock]] in the parameters metadata' do
    m = NoBlockParameterSpecs.instance_method(:no_block)
    m.parameters.should == [[:noblock]]
    m.arity.should == 0
    NoBlockParameterSpecs.instance_method(:one_arg).parameters.should == [[:req, :x], [:noblock]]
  end
end

describe 'Proc with an &nil parameter' do
  it 'runs when called without a block' do
    np = proc { |x, &nil| x }
    np.call(:a).should == :a
    np.parameters.should == [[:opt, :x], [:noblock]]

    l = -> (x, &nil) { x }
    l.(2).should == 2
  end

  it 'raises when the call passes an explicit block' do
    np = proc { |&nil| }
    -> { np.call(&proc {}) }.should raise_error(ArgumentError, 'no block accepted')
    -> { NoBlockParameterSpecs.with_block { np.call {} } }.should raise_error(ArgumentError, 'no block accepted')
  end
end
