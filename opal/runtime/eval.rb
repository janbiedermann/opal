# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true

module ::Opal
  # Opal.eval and Opal.compile for programs that did not `require
  # 'opal-parser'` themselves: calling either provisions the parser here.
  # The require is dynamic (the name only exists as a string), so bundles
  # that never eval don't carry the compiler, and where the library cannot
  # load the call raises instead of looping back into the stub below.
  def self.load_parser
    unless `Opal.loaded_features.includes('opal-parser')`
      `Opal.require('opal-parser')`

      if `!Opal.loaded_features.includes('opal-parser')`
        ::Kernel.raise ::LoadError, "You need to provision opal-parser yourself in this environment"
      end
    end
  end

  %x{
    if (Opal.eval === undefined) {
      #{
        def self.eval(str)
          `Opal.load_parser()`
          `Opal.eval(str)`
        end
      }
    }
  }

  %x{
    if (Opal.compile === undefined) {
      #{
        def self.compile(str, options)
          `Opal.load_parser()`
          `Opal.compile(str, options)`
        end
      }
    }
  }
end

# The trailing expression outside the module, as in the other runtime files:
# a runtime-mode file whose top level is a lone module gets `return` wrapped
# around the whole spliced module body, which JS reads as a bare return -
# the entire module goes dead.
::Opal
