require 'spec_helper'
require 'yaml'

# stdlib/yaml.rb over the vendored js-yaml 5 fork (stdlib/dependencies/
# js-yaml): the fork's Ruby dialect builds Hashes, answers nil and throws
# Ruby exceptions by itself; stdlib/yaml.rb adds the merge key and the
# no-content answer on top.

describe 'YAML' do
  it 'loads a document as nested Ruby Hashes and Arrays' do
    loaded = YAML.load("a: 1\nb:\n  c: [1, 2, {d: e}]\n")
    loaded.should == { 'a' => 1, 'b' => { 'c' => [1, 2, { 'd' => 'e' }] } }
    loaded.class.should == Hash
    loaded['b'].class.should == Hash
    loaded['b']['c'].class.should == Array
    loaded['b']['c'][2].class.should == Hash
  end

  it 'answers Ruby nil for null scalars' do
    loaded = YAML.load("tilde: ~\nempty:\nnull_value: null\n")
    loaded['tilde'].should be_nil
    loaded['empty'].should be_nil
    loaded['null_value'].should be_nil
    # a plain `null:` key is a null scalar too: the key is nil, not "null"
    loaded = YAML.load("null: value\n")
    loaded.key?(nil).should == true
    loaded[nil].should == 'value'
  end

  it 'keeps keys that are not strings as themselves' do
    loaded = YAML.load("~: tilde\n1: number\n")
    loaded[nil].should == 'tilde'
    loaded[1].should == 'number'
    loaded.key?(nil).should == true
    loaded.key?(1).should == true
  end

  it 'folds merge (<<) keys, as Ruby YAML does' do
    YAML.load("m:\n  <<: {a: 1}\n  b: 2\n").should == { 'm' => { 'a' => 1, 'b' => 2 } }
  end

  it 'answers nil for a document without content' do
    YAML.load('').should be_nil
    YAML.load("\n").should be_nil
    YAML.load("# only a comment\n").should be_nil
  end

  it 'raises a rescuable YAML::SyntaxError with the position, for bad documents' do
    -> { YAML.load("bad: [1,") }.should raise_error(YAML::SyntaxError)
    -> { YAML.load("--- a\n--- b\n") }.should raise_error(YAML::SyntaxError)
    -> { YAML.load("a: 1\na: 2\n") }.should raise_error(YAML::SyntaxError)
  end

  it 'reads a file with load_path' do
    path = File.expand_path('fixtures/sample.yml', __dir__)
    loaded = YAML.load_path(path)
    loaded['name'].should == 'sample'
    loaded['dependencies'].should == ['json']
  end
end
