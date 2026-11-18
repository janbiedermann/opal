# helpers: deny_frozen_access
# backtick_javascript: true
# use_strict: true

class Enumerator
  class Generator
    include ::Enumerable

    # the marker Enumerator#peek_values uses to tell the generator form's
    # walk (whose end value rides the gen_end field) from a source-method
    # walk (whose each answer *is* the end value). It rides the
    # $$prototype - class-level JS properties are not on instances' chain.
    `self.$$prototype.$$is_generator = true`

    def initialize(&block)
      `$deny_frozen_access(self)`

      ::Kernel.raise ::LocalJumpError, 'no block given' unless block

      @block = block
    end

    def each(*args, &block)
      yielder = Yielder.new(&block)

      %x{
        var end_value = nil;
        try {
          args.unshift(#{yielder});

          end_value = Opal.yieldX(#{@block}, args);
        }
        catch (e) {
          if (e && e.$thrower_type == "breaker") {
            end_value = e.$v;
            self.gen_end = end_value;
            return e.$v;
          }
          else {
            throw e;
          }
        }
        // CRuby's end-of-walk StopIteration#result for the generator form
        // is the body's return value; the #each answer stays the generator.
        self.gen_end = end_value;
      }

      self
    end
  end
end
