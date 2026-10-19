# backtick_javascript: true
# use_strict: true

class Enumerator
  class Yielder
    def initialize(&block)
      @block = block
      # rubocop:disable Lint/Void
      self
      # rubocop:enable Lint/Void
    end

    def yield(*values)
      # keyword arguments reach Yielder#yield as a trailing positional
      # Hash (CRuby turns them into one of the yielded values), and bare
      # zero-value yields reach the consumer as nil through the
      # Enumerable packing - Enumerator#each keeps them unpacked
      %x{
        var value = Opal.yieldX(#{@block}, values);

        if (value && value.$thrower_type == "break") {
          throw value;
        }

        // CRuby's block_call answer is never JS-undefined: an Enumerable
        // iteration step answers nil
        return value === undefined ? nil : value;
      }
    end

    def <<(value)
      self.yield(value)

      self
    end

    def to_proc
      proc do |*values|
        self.yield(*values)
      end
    end
  end
end
