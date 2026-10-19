describe 'Module#const_source_location' do
  it 'answers an empty location for constants defined by the Opal core' do
    # Opal corelib/opal sources are the analogue of CRuby C-defined
    # constants: const_source_location answers [] rather than a stamp
    # pointing into the core sources.
    Object.const_source_location(:String).should == []
    Object.const_source_location(:Object).should == []
    Object.const_source_location(:Errno).should == []
  end

  it 'answers the call site for an unresolved autoload entry' do
    mod = Module.new
    line = __LINE__ + 1
    mod.autoload :OpalCslAuto, 'nonexisting_opal_csl'
    mod.const_source_location(:OpalCslAuto).should == [__FILE__, line]
    mod.const_source_location(:OpalCslAuto, false).should == [__FILE__, line]
  ensure
    mod.send :remove_const, :OpalCslAuto
  end

  it 'finds a dynamically assigned constant location under the receiver' do
    mod = Module.new
    line = __LINE__ + 1
    mod.const_set :OpalCslConst, 1
    mod.const_source_location(:OpalCslConst).should == [__FILE__, line]
    mod.const_source_location(:OpalCslConst, false).should == [__FILE__, line]
    mod.const_source_location(:NoSuchOpalCslConst).should == nil
  ensure
    mod.send :remove_const, :OpalCslConst
  end
end
