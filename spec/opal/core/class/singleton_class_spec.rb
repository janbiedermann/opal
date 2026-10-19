require 'spec_helper'
require 'opal/full'

describe 'Singleton class naming' do
  it 'nests the anonymous class a singleton class is attached to' do
    klass = Class.new
    klass.singleton_class.to_s.should == "#<Class:#{klass.to_s}>"
    klass.singleton_class.to_s.should =~ /\A#<Class:#<Class:0x[0-9a-f]+>>\z/
  end

  it 'nests one level per singleton class of a singleton class' do
    klass = Class.new
    klass.singleton_class.singleton_class.to_s.should =~ /\A#<Class:#<Class:#<Class:0x[0-9a-f]+>>>\z/
  end

  it 'names the anonymous class an object is an instance of' do
    Object.new.singleton_class.to_s.should =~ /\A#<Class:#<Object:0x[0-9a-f]+>>\z/
    Class.new.new.singleton_class.to_s.should =~ /\A#<Class:#<#<Class:0x[0-9a-f]+>:0x[0-9a-f]+>>\z/
  end

  it 'keeps naming the singleton class of a named class by that name' do
    String.singleton_class.to_s.should == '#<Class:String>'
    Object.singleton_class.to_s.should == '#<Class:Object>'
  end
end

describe 'Singleton classes in ObjectSpace' do
  it 'shows the singleton class a caller asked for' do
    klass = Class.new
    singleton = klass.singleton_class
    meta = singleton.singleton_class
    all = ObjectSpace.each_object(Class).to_a
    all.should.include?(singleton)
    all.should.include?(meta)
  end

  it 'does not count a singleton class as an instance of itself' do
    # (the metaclasses an is_a walk materializes above it stay hidden, and two
    # anonymous singletons must not read as one class)
    klass = Class.new.singleton_class
    klass.is_a?(klass).should == false
    ObjectSpace.each_object(Class).select { |c| klass.is_a? c }
      .find { |c| c.inspect.include? klass.inspect }.should == nil
  end
end
