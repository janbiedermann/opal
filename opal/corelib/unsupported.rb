# backtick_javascript: true
# use_strict: true

class ::String
  `var ERROR = "String#%s not supported. Mutable String methods are currently not supported in Opal."`

  %i[
    << []= capitalize! chomp! chop! clear concat delete! delete_prefix!
    delete_suffix! downcase! encode! gsub! insert lstrip! prepend replace reverse! rstrip!
    scrub! setbyte slice! squeeze! strip! sub! succ! swapcase! tr! tr_s! unicode_normalize! upcase!
  ].each do |method_name|
    define_method method_name do |*|
      ::Kernel.raise ::NotImplementedError, `ERROR.replace("%s", method_name)`
    end
  end

  # CRuby's next! is an alias of succ! (one definition site, so
  # instance_method(:next!) == instance_method(:succ!) holds); the stub
  # loop would answer two distinct bodies, so alias it for real.
  alias next! succ!
end

class ::Module
  # Module#public/#private/#protected got real visibility-list implementations
  # in corelib/module.rb; the old stubs (public and the private/protected
  # aliases of it) loaded after and would clobber them. private/
  # public_class_method are now the singleton-side visibility commands in
  # module.rb too, public_instance_method is the visibility-aware Method
  # fetch there, and private_constant/public_constant are the per-constant
  # privacy marks (the qualified-lookup gate lives in runtime/const.rb).
end

module ::Kernel
  # Kernel#private_methods/#protected_methods are real in corelib/kernel.rb
  # (the mark-table walk); Kernel#private_instance_methods and friends stay
  # Module-only, as in CRuby.
  def eval(*)
    ::Kernel.raise ::NotImplementedError, "To use Kernel#eval, you must first require 'opal-parser'. "\
                                          "See https://github.com/opal/opal/blob/#{RUBY_ENGINE_VERSION}/docs/opal_parser.md for details."
  end

  %x{ Opal.kernel_function('eval') }
end

# CRuby's top-level visibility commands act on the toplevel definee (Object);
# the main singletons mirror Module's entry points and redirect, so `public
# :x` at toplevel (and in eval with the toplevel binding) flips Object's mark.
def self.public(*methods)
  ::Object.public(*methods)
end

def self.private(*methods)
  ::Object.private(*methods)
end
