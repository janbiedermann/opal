# helpers: slice, coerce_to, deny_frozen_access, send, respond_to
# backtick_javascript: true
# use_strict: true

require 'corelib/enumerable'

class ::Enumerator
  include ::Enumerable

  `self.$$prototype.$$is_enumerator = true`

  def self.for(object, method = :each, *args, &block)
    %x{
      var obj = #{allocate};

      obj.object = object;
      obj.size   = block;
      obj.method = method;
      obj.args   = args;
      obj.cursor = 0;

      return obj;
    }
  end

  # CRuby's Enumerator.produce: the enumeration of block(prev) applied
  # repeatedly. With an initial value it is the first element; without
  # one the sequence starts with the block's first call (its argument
  # is the if_none value, which is never yielded itself). The block
  # raising StopIteration ends the enumeration. The size: keyword sets
  # the enumerator's size (callable like Enumerator.new's), and an
  # omitted one is infinite; the signature is written with *args/**kwargs
  # so the unknown-keyword ArgumentError reads CRuby's way whatever the
  # arity-check flag does.
  def self.produce(*args, **kwargs, &block)
    if block.nil?
      ::Kernel.raise ::ArgumentError, 'no block given'
    end
    if args.length > 1
      ::Kernel.raise ::ArgumentError,
        "wrong number of arguments (given #{args.length}, expected 0..1)"
    end
    unknown = kwargs.keys.reject { |k| k == :size }
    unless unknown.empty?
      names = unknown.map { |k| ":#{k}" }.join(', ')
      ::Kernel.raise ::ArgumentError, "unknown keywords: #{names}"
    end

    # Enumerator.new's generator form takes the size as its argument;
    # the default is a callable (Infinity is not an Integer, to_int
    # would reject it, and a size coerced at construction is exactly
    # CRuby's TypeError for a non-integer size:)
    size = kwargs.key?(:size) ? kwargs[:size] : proc { Float::INFINITY }

    if args.length > 0
      Enumerator.new(size) do |y|
        value = args[0]
        loop do
          y << value
          begin
            value = block.call(value)
          rescue StopIteration
            break
          end
        end
      end
    else
      Enumerator.new(size) do |y|
        value = block.call(nil)
        loop do
          y << value
          begin
            value = block.call(value)
          rescue StopIteration
            break
          end
        end
      end
    end
  end

  def initialize(*, &block)
    `$deny_frozen_access(self)`

    unless block
      # Ruby 4.0 removed the constructor without a block (the delegating
      # form is built by Enumerator.for / Kernel#to_enum instead)
      ::Kernel.raise ::ArgumentError, 'tried to create Proc object without a block'
    end

    @cursor = 0
    @object = Generator.new(&block)
    @method = :each
    @args   = []
    @size   = `arguments.length > 0 ? arguments[0] : nil`

    # a callable size stays as-is, Infinity stays (CRuby does not run
    # to_int over it), anything else is coerced to an Integer
    if `self.size !== nil && self.size !== undefined && self.size !== Infinity` && !@size.respond_to?(:call)
      @size = `$coerce_to(#{@size}, Opal.Integer, 'to_int')`
    end

    self
  end

  def each(*args, &block)
    %x{
      // @args + args, but args is already a fresh array when @args is empty
      if (self.args.length !== 0) args = [...self.args, ...args];

      if (block === nil) {
        // no new arguments: the enumerator answers itself; with new
        // arguments CRuby builds a fresh one (through allocate - the
        // Ruby 4.0 constructor always needs a block), sized nil
        if (args.length === self.args.length) return self;

        var obj = self.$class().$allocate();
        obj.object = self.object;
        obj.method = self.method;
        obj.args   = args;
        obj.cursor = 0;
        obj.size   = nil;
        return obj;
      }

      return $send(self.object, self.method, args, block);
    }
  end

  def size
    %x{
      const size = self.size;
      if (size === undefined || size === nil) return nil;
      if ($respond_to(size, '$call')) return $send(size, 'call', self.args);
      return size;
    }
  end

  def with_index(offset = 0, &block)
    offset = if offset
               `$coerce_to(offset, Opal.Integer, 'to_int')`
             else
               0
             end

    return enum_for(:with_index, offset) { size } unless block

    %x{
      var result, index = offset;

      self.$each.$$p = function() {
        var param = #{::Opal.destructure(`arguments`)},
            value = block(param, index);

        index++;

        return value;
      }

      return self.$each();
    }
  end

  def each_with_index(&block)
    return enum_for(:each_with_index) { size } unless block_given?

    # CRuby walks through Enumerator#each, which re-dispatches the source
    # method with the wrapper block, and answers THAT call's result
    # (select.each_with_index { true } answers the selected Array); the
    # wrapper takes each yield as one entry (multi-value yields pack).
    %x{
      var index = 0;

      function ewi_wrapper() {
        index++;
        return block(Opal.enum_entry(arguments), index - 1);
      }

      return $send(self, 'each', [], ewi_wrapper);
    }
  end

  def rewind
    @cursor = 0

    self
  end

  def peek_values
    %x{
      if (self.values === undefined || self.values === nil) {
        // @values ||= map { |*i| i }, with the block as a JS function so the
        // walk doesn't pay a Ruby block call per element (the JS function
        // sees the raw yielded values, as next_values needs them)
        const values = [];
        self.$each.$$p = function () { values.push(Array.prototype.slice.call(arguments)); };
        var walk_answer = self.$each();
        self.values = values;
        // the value the walk ends on is CRuby's end-of-walk
        // StopIteration#result: the generator form records it on the
        // Generator (its each answers the generator itself), a
        // source-method walk answers the source method's return value
        self.walk_end = self.object.$$is_generator ? self.object.gen_end : walk_answer;
      }
      if (self.cursor >= self.values.length) {
        #{raise_end_of_iteration}
      }
      return self.values[self.cursor];
    }
  end

  # The end-of-walk StopIteration carries the walk's end value as
  # #result (CRuby's loop { e.next } answers it through StopIteration,
  # Kernel#loop returns): the generator body's return value or the
  # source method's. Built at Ruby level so raise bookkeeping stays
  # intact; @walk_end is only set once the walk has run.
  def raise_end_of_iteration
    exc = ::StopIteration.new('iteration reached an end')
    exc.instance_variable_set(:@result, @walk_end) if `#@walk_end !== undefined`
    ::Kernel.raise exc
  end

  def peek
    %x{
      const values = self.$peek_values();
      return values.length === 0 ? nil : (values.length === 1 ? values[0] : values);
    }
  end

  def next_values
    %x{
      const out = self.$peek_values();
      self.cursor += 1;
      return out;
    }
  end

  def next
    %x{
      const values = self.$next_values();
      return values.length === 0 ? nil : (values.length === 1 ? values[0] : values);
    }
  end

  def feed(arg)
    raise NotImplementedError, "Opal doesn't support Enumerator#feed"
  end

  def +(other)
    ::Enumerator::Chain.new(self, other)
  end

  def inspect
    # an Enumerator.allocate has had no slots set yet (CRuby answers
    # "uninitialized"; undefined ivars are falsy through $truthy)
    return "#<#{self.class}: uninitialized>" unless @object && @method

    result = "#<#{self.class}: #{@object.inspect}:#{@method}"

    if @args.any?
      result += "(#{@args.inspect[::Range.new(1, -2)]})"
    end

    result + '>'
  end

  alias with_object each_with_object

  # Enumerator.product(*elements) - the Cartesian product walked through
  # each argument's #each_entry, the last argument cycling fastest
  def self.product(*args, **kwargs, &block)
    unless kwargs.empty?
      names = kwargs.keys.map { |name| ":#{name}" }
      ::Kernel.raise ::ArgumentError, "unknown keyword#{'s' if kwargs.size > 1}: #{names.join(', ')}"
    end

    product = Product.new(args)

    if block
      product.each(&block)
      return nil
    end

    product
  end

  autoload :ArithmeticSequence, 'corelib/enumerator/arithmetic_sequence'
  autoload :Chain, 'corelib/enumerator/chain'
  autoload :Generator, 'corelib/enumerator/generator'
  autoload :Product, 'corelib/enumerator/product'
  autoload :Lazy, 'corelib/enumerator/lazy'
  autoload :Yielder, 'corelib/enumerator/yielder'
end
