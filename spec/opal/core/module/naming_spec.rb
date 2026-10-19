require 'spec_helper'

module OpalNamingSpecs
  module Container; end
end

# Pins of the constant-assignment naming model (opal/runtime/boot.js
# $const_set + Module#name walk), each shape verified against CRuby 4.0.
describe "Module naming on constant assignment" do
  it "names an unnamed module under an anonymous base with the inspect head" do
    m = Module.new
    m::N = Module.new
    m::N.name.should =~ /\A#<Module:0x\h+>::N\z/
  end

  it "renames through a permanent path and re-roots the anonymous base" do
    m = Module.new
    m::N = Module.new
    OpalNamingSpecs::NamedOnce = m::N
    begin
      m::N.name.should == "OpalNamingSpecs::NamedOnce"
    ensure
      OpalNamingSpecs.send(:remove_const, :NamedOnce)
    end
  end

  it "re-names a named-but-anonymous-headed module through a permanent path" do
    m2 = Module.new
    module m2::Q; end
    OpalNamingSpecs::Container::Y = m2::Q
    begin
      m2::Q.name.should == "OpalNamingSpecs::Container::Y"
    ensure
      OpalNamingSpecs::Container.send(:remove_const, :Y)
    end
  end

  it "keeps the first path when a named module is assigned again under the same anonymous base" do
    mm = Module.new
    module mm::M; end
    mm::N = mm::M
    mm::M.name.should =~ /\A#<Module:0x\h+>::M\z/
  end

  it "keeps the first name when an unnamed module lands on two constants of an anonymous module" do
    m = Module.new
    x = Module.new
    m::N = x
    m::M = x
    m::M.name.should =~ /\A#<Module:0x\h+>::N\z/
  end

  it "re-names a module whose temporary name was cleared" do
    m = Module.new
    m::N = Module.new
    m::N.set_temporary_name(nil)
    m::M = m::N
    m::M.name.should =~ /\A#<Module:0x\h+>::M\z/
  end

  it "leaves a permanently named module alone under an anonymous cref" do
    ms = Module.new
    module ms::NN; end
    OpalNamingSpecs::Container::F = ms::NN
    begin
      ms::NN::F = OpalNamingSpecs::Container::F
      OpalNamingSpecs::Container::F.name.should == "OpalNamingSpecs::Container::F"
    ensure
      OpalNamingSpecs::Container.send(:remove_const, :F)
    end
  end
end
