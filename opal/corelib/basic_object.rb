# use_strict: true
# backtick_javascript: true

class ::BasicObject
  def initialize(*)
  end

  def ==(other)
    `self === other`
  end

  def eql?(other)
    self == other
  end

  alias equal? ==

  def __id__
    %x{
      if (self.$$id != null) {
        return self.$$id;
      }
      Opal.prop(self, '$$id', Opal.uid());
      Opal.id_register(self, self.$$id);
      return self.$$id;
    }
  end

  def __send__(symbol, *args, &block)
    %x{
      if (!symbol.$$is_string) {
        #{raise ::TypeError, "#{inspect} is not a symbol nor a string"}
      }

      var func = self[Opal.jsid(symbol)];

      if (func) {
        if (block !== nil) {
          func.$$p = block;
        }

        return func.apply(self, args);
      }

      if (block !== nil) {
        self.$method_missing.$$p = block;
      }

      return self.$method_missing.apply(self, [symbol, ...args]);
    }
  end

  def !
    false
  end
  ::Opal.pristine :!

  def !=(other)
    !(self == other)
  end

  def instance_eval(*args, &block)
    if block.nil? && `!!Opal.compile`
      ::Kernel.raise ::ArgumentError, 'wrong number of arguments (0 for 1..3)' unless (1..3).cover? args.size

      string, file, lineno = *args
      default_eval_options = { file: file || '(eval)', eval: true }
      # eval: coverage measures the string too (Coverage.eval_coverage)
      if `Opal.coverage_eval_on()`
        string = ::Coverage.eval_coverage(string, file, lineno, default_eval_options)
      end
      compiling_options = __OPAL_COMPILER_CONFIG__.merge(default_eval_options)
      compiled = ::Opal.compile string, compiling_options
      block = ::Kernel.proc do
        %x{new Function("Opal,self", "return " + compiled)(Opal, self)}
      end
    elsif block.nil? && args.length >= 1 && args.first[0] == '@'
      # get instance variable
      return instance_variable_get(args.first)
    elsif args.any?
      ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{args.size} for 0)"
    end

    %x{
      var old = block.$$s,
          result;

      block.$$s = null;

      // Need to pass $$eval so that method definitions know if this is
      // being done on a class/module. Cannot be compiler driven since
      // send(:instance_eval) needs to work.
      if (self.$$is_a_module) {
        self.$$eval = true;
        try {
          result = block.call(self, self);
        }
        finally {
          self.$$eval = false;
        }
      }
      else {
        result = block.call(self, self);
      }

      block.$$s = old;

      return result;
    }
  end

  def instance_exec(*args, &block)
    ::Kernel.raise ::ArgumentError, 'no block given' unless block

    %x{
      var block_self = block.$$s,
          result;

      block.$$s = null;

      if (self.$$is_a_module) {
        self.$$eval = true;
        try {
          result = block.apply(self, args);
        }
        finally {
          self.$$eval = false;
        }
      }
      else {
        result = block.apply(self, args);
      }

      block.$$s = block_self;

      return result;
    }
  end

  def singleton_method_added(*)
  end

  def singleton_method_removed(*)
  end

  def singleton_method_undefined(*)
  end

  def method_missing(symbol, *args, &block)
    # Ruby 4.1 Proc#refined: while a refined proc runs, a call to a name the
    # receiver lacks resolves against the refinements on the dynamic stack
    # (see Opal.refinement_lookup); NoMethodError only when none answers.
    if `Opal.refinement_stack.length > 0`
      body = `Opal.refinement_lookup(self, symbol)`
      if `body !== undefined`
        return `Opal.send2(self, body, symbol, args, block, nil)`
      end
    end
    ::Kernel.raise ::NoMethodError.new(
      nil, symbol, args, receiver: self
    ), nil, ::Kernel.caller(1)
  end

  ::Opal.pristine(self, :method_missing)

  def respond_to_missing?(method_name, include_all = false)
    false
  end

  # CRuby's BasicObject private hooks: probed private_instance_methods(false)
  # is exactly initialize, method_missing and the three singleton_method_*
  # hooks (respond_to_missing? and initialize ride the defn auto-rule).
  %x{
    Opal.mark_private(self, '$method_missing');
    Opal.mark_private(self, '$singleton_method_added');
    Opal.mark_private(self, '$singleton_method_removed');
    Opal.mark_private(self, '$singleton_method_undefined');
  }
end
