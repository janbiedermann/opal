# backtick_javascript: true

class << self
  def to_s
    'main'
  end

  def include(mod)
    ::Object.include mod
  end

  def ruby2_keywords(*names)
    ::Object.ruby2_keywords(*names)
  end
  private :ruby2_keywords

  def autoload(*args)
    `Opal.Object.$autoload.apply(Opal.Object, args)`
  end

  # Compiler overrides this method
  def using(mod)
    ::Kernel.raise 'main.using is permitted only at toplevel'
  end
end

# CRuby's Kernel#autoload/#autoload? are private Kernel instance functions
# that work on the toplevel constant table (Object); corelib/kernel.rb's
# kernel_fun names mark them private and pin that visibility through the
# redefinitions below. The Kernel module's singleton pair redirects to
# Object as the instance forms do (Module's inherited entry would run
# against Kernel's own constant table).
module ::Kernel
  def autoload(const, path, file = nil, line = nil)
    ::Object.instance_method(:autoload).bind_call(::Object, const, path, file, line)
  end

  def autoload?(const)
    ::Object.instance_method(:autoload?).bind_call(::Object, const)
  end

  def self.autoload(const, path, file = nil, line = nil)
    ::Object.autoload(const, path, file, line)
  end

  def self.autoload?(const)
    ::Object.autoload?(const)
  end
end

# CRuby's Kernel#autoload/#autoload? are private Kernel instance functions
# that work on the toplevel constant table (Object); the Kernel module's own
# singleton answer comes through Module. These bodies serve instance-form
# calls, and corelib/kernel.rb's kernel_fun marks them private; the slot is
# found at the Object entry the same way CRuby's containment reaches it.
module ::Kernel
  def autoload(const, path, file = nil, line = nil)
    ::Object.instance_method(:autoload).bind_call(::Object, const, path, file, line)
  end

  def autoload?(const)
    ::Object.instance_method(:autoload?).bind_call(::Object, const)
  end

  # CRuby's Kernel.singleton_methods(false) names autoload/autoload? in the
  # module's own singleton table; Module's inherited entry would run against
  # Kernel's own table, so these redirect to Object as the instance forms do.
  def self.autoload(const, path, file = nil, line = nil)
    ::Object.autoload(const, path, file, line)
  end

  def self.autoload?(const)
    ::Object.autoload?(const)
  end
end
