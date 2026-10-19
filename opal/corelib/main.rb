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
# that work on the cref; the compiler rewrites bare and self-qualified
# calls to the lexical nesting, so these slots answer only explicit
# non-self receivers and older compiled code - they redirect to Object like
# CRuby's toplevel cref. (Binding Module's entries through Object's chain
# would find *these* Kernel slots and recurse forever.) The Kernel
# module's singleton pair redirects to Object too: Module's inherited
# entry would run against Kernel's own constant table.
module ::Kernel
  def autoload(const, path, file = nil, line = nil)
    ::Object.autoload(const, path, file, line)
  end

  def autoload?(const)
    ::Object.autoload?(const)
  end

  # Ruby 4.1; the compiler stamps the call-site file, the same shape the
  # Module method takes (see corelib/module.rb).
  def autoload_relative(const, path, file = nil)
    ::Object.autoload_relative(const, path, file)
  end

  # CRuby's Kernel.singleton_methods(false) names autoload/autoload? in the
  # module's own singleton table; Module's inherited entry would run
  # against Kernel's own table, so these redirect to Object as the
  # instance forms do.
  def self.autoload(const, path, file = nil, line = nil)
    ::Object.autoload(const, path, file, line)
  end

  def self.autoload?(const)
    ::Object.autoload?(const)
  end

  def self.autoload_relative(const, path, file = nil)
    ::Object.autoload_relative(const, path, file)
  end
end
