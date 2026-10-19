require 'spec_helper'

# The two alias deprecations Ruby 4.1 adds (neither example is in the
# pinned ruby/spec for the fallback shape; the prepend one is filtered
# there by version guard). MSpec runs with Warning[:deprecated] enabled
# and $VERBOSE false, exactly the shape the gate must answer warning-for.
ruby_version_is '4.1' do
  describe 'Kernel#alias deprecation (Object fallback in a module)' do
    it 'warns when alias_method only reaches the original through Object' do
      -> {
        Module.new { alias_method :spec_fallback_to_s, :to_s }
      }.should complain(/the fallback to Object for alias of 'to_s' in module '.*' is deprecated and will be removed in Ruby 4\.3/)
    end

    it 'warns for the alias keyword too' do
      -> {
        Module.new { alias spec_fallback_inspect inspect }
      }.should complain(/the fallback to Object for alias of 'inspect'/)
    end

    it 'is silent when the module defines the original itself' do
      -> {
        Module.new do
          def spec_own_meth; end
          alias_method :spec_alias_own, :spec_own_meth
        end
      }.should_not complain
    end
  end

  describe 'Kernel#alias deprecation (module prepended to the aliasing entry)' do
    it 'warns when the original comes from a module prepended to the same entry' do
      mod = Module.new { def spec_prep_meth; end }
      -> {
        Class.new { prepend mod; alias_method :spec_prep_alias, :spec_prep_meth }
      }.should complain(/aliasing .*#spec_prep_meth defined in a prepended module .* is deprecated and will be removed in Ruby 4\.3/)
    end

    it 'is silent when the module was prepended to an ancestor' do
      mod = Module.new { def spec_prep_meth; end }
      base = Class.new { prepend mod }
      -> {
        Class.new(base) { alias_method :spec_prep_alias, :spec_prep_meth }
      }.should_not complain
    end

    it 'is silent when the original comes from an included module' do
      mod = Module.new { def spec_prep_meth; end }
      -> {
        Class.new { include mod; alias_method :spec_prep_alias, :spec_prep_meth }
      }.should_not complain
    end
  end
end
