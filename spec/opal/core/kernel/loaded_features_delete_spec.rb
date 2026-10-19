# the fixture, required statically so the builder embeds it into every
# runner's payload (a dynamic-only require would carry no file into the
# browser runs); the examples below delete it and re-require by the same
# requirable name, which every platform's loader can re-run
require "opal/core/kernel/fixtures/loaded_features_reload"

describe 'Kernel#load' do
  it 'answers LoadError for a file that is not there' do
    -> { load './no_such_file_for_opal.rb' }.should raise_error(LoadError)
  end
end

describe '$LOADED_FEATURES.delete' do
  before :all do
    @fixture = "opal/core/kernel/fixtures/loaded_features_reload"
    $LOADED_FEATURES.delete(@fixture)
    $LOADED_FEATURES_RELOADS = 0
  end

  after :each do
    $LOADED_FEATURES.delete(@fixture)
    $LOADED_FEATURES_RELOADS = 0
  end

  it 're-arms the require cache so the next require runs the file again' do
    require(@fixture).should == true
    $LOADED_FEATURES_RELOADS.should == 1

    $LOADED_FEATURES.delete(@fixture)
    require(@fixture).should == true
    $LOADED_FEATURES_RELOADS.should == 2
  end

  it 'keeps a required file cached while it is not deleted' do
    require(@fixture).should == true
    require(@fixture).should == false
    $LOADED_FEATURES_RELOADS.should == 1
  end

  it 'drops the feature from the loaded list' do
    require @fixture
    $LOADED_FEATURES.include?(@fixture).should == true
    $LOADED_FEATURES.delete(@fixture)
    $LOADED_FEATURES.include?(@fixture).should == false
  end

  it 'reaches the entry of an absolute require when given that path' do
    # Opal's require bookkeeping is name-normalized: deleting works for the
    # form the require used, and normalize drops the leading "/" and the
    # extension, so an absolute require and an absolute delete agree (the
    # library/coverage specs' after :each deletes absolute fixture paths
    # it also required absolutely)
    abs = File.join(Dir.pwd, "opal/core/kernel/fixtures/loaded_features_reload.rb")
    require(abs).should == true
    $LOADED_FEATURES.delete(abs)
    require(abs).should == true
    $LOADED_FEATURES_RELOADS.should >= 2
  end
end
