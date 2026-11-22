# helpers: slice, each_ivar
# backtick_javascript: true
# use_strict: true

class ::Proc < `Function`
  `Opal.prop(self.$$prototype, '$$is_proc', true)`
  `Opal.prop(self.$$prototype, '$$is_lambda', false)`

  def self.new(*args, &block)
    unless block
      ::Kernel.raise ::ArgumentError, 'tried to create a Proc object without a block'
    end

    # the JS side reads the runtime registry for this class (Opal.Proc);
    # a subclass calling .new takes the allocation path below
    if `self === Opal.Proc`
      `block.$$p = nil`
      return block
    end

    # a Proc subclass: the instance must be a new callable of this class
    # (CRuby allocates + initializes; the block is bound by .new itself -
    # an initialize that does not 'super' still gets a callable instance),
    # then initialize runs with the args and the block
    %x{
      var klass = self,
          proc = $proc_copy(block, klass);
      block.$$p = nil;
      Opal.send(proc, 'initialize', args, block);
      return proc;
    }
  end

  # CRuby refuses to allocate a Proc: no allocator is defined (subclasses
  # inherit that refusal).
  def self.allocate
    ::Kernel.raise ::TypeError, "allocator undefined for #{name}"
  end

  %x{
    // one copy of a proc body: a wrapper delegating to the original block,
    // stamped with the callable markers (lambda-ness, arity, parameters,
    // scope and break/return tokens) and, for subclasses, with the class
    // and the method-bearing prototype chain.
    function $proc_copy(body, klass) {
      var copy = function () {
        return body.apply(this, arguments);
      };
      copy.$$original_proc = body;
      copy.$$is_proc = true;
      copy.$$is_lambda = !!body.$$is_lambda;
      if (body.$$arity != null) { copy.$$arity = body.$$arity; }
      if (body.$$parameters) { copy.$$parameters = body.$$parameters; }
      if (body.$$source_location) { copy.$$source_location = body.$$source_location; }
      if (body.$$s) { copy.$$s = body.$$s; }
      if (body.$$brk) { copy.$$brk = body.$$brk; }
      if (body.$$ret) { copy.$$ret = body.$$ret; }
      // the wrapper takes 0 declared params; keep the body's arity visible
      Object.defineProperty(copy, 'length', { value: body.length, configurable: true });
      if (klass && klass !== Opal.Proc) {
        copy.$$class = klass;
        Object.setPrototypeOf(copy, klass.$$prototype);
      }
      return copy;
    }
  }

  %x{
    function $call_lambda(self, args) {
      if (self.$$ret) {
        try {
          return self.apply(null, args);
        } catch (err) {
          if (err === self.$$ret) {
            return err.$v;
          } else {
            throw err;
          }
        }
      } else {
        return self.apply(null, args);
      }
    }

    function $call_proc(self, args) {
      if (self.$$brk) {
        try {
          return Opal.yieldX(self, args);
        } catch (err) {
          if (err === self.$$brk) {
            return err.$v;
          } else {
            throw err;
          }
        }
      } else {
        return Opal.yieldX(self, args);
      }
    }
  }

  def call(*args, &block)
    %x{
      if (block !== nil) self.$$p = block;
      if (self.$$is_lambda) return $call_lambda(self, args);
      return $call_proc(self, args);
    }
  end

  def >>(other)
    ::Kernel.proc do |*args, &block|
      out = call(*args, &block)
      other.call(out)
    end
  end

  def <<(other)
    ::Kernel.proc do |*args, &block|
      out = other.call(*args, &block)
      call(out)
    end
  end

  def to_proc
    self
  end

  # Marks the proc as passing keywords on through a final *args hash (see
  # Module#ruby2_keywords): the flag lives on the underlying body, shared
  # through dup, and the shape check mirrors CRuby's warning for procs that
  # take keywords, post arguments, or no splat. Opal's runtime keyword-flag
  # semantics (the **kwsplat flag copy and the *splat copy-and-unflag) live
  # in the call sites, independent of this marker.
  def ruby2_keywords
    body = `self.$$p == null || self.$$p === nil ? self : self.$$p`
    params = `body.$$parameters`
    if `params != undefined && !Opal.ruby2_keywords_shape(params)`
      ::Kernel.warn "Skipping set of ruby2_keywords flag for proc (proc accepts keywords or post arguments or proc does not accept argument splat)"
      return self
    end
    `body.$$is_ruby2_keywords = true`
    self
  end

  def lambda?
    # This method should tell the user if the proc tricks are unavailable,
    # (see Proc#lambda? on ruby docs to find out more).
    `!!self.$$is_lambda`
  end

  def arity
    %x{
      if (self.$$is_curried) {
        return -1;
      } else if (self.$$arity != null) {
        return self.$$arity;
      } else {
        return self.length;
      }
    }
  end

  def source_location
    `if (self.$$is_curried) { return nil; }`
    `self.$$source_location` || nil
  end

  def binding
    `if (self.$$is_curried) { #{::Kernel.raise ::ArgumentError, "Can't create Binding"} }`

    if defined? ::Binding
      ::Binding.new(nil, [], `self.$$s`, source_location)
    end
  end

  def parameters(lambda: undefined)
    %x{
      if (self.$$is_curried) {
        return #{[[:rest]]};
      } else if (self.$$parameters) {
        // an absent or nil lambda: reads the proc's own lambda-ness
        // (Opal nil is a JS-truthy object, so === nil decides)
        var is_lambda = (lambda === undefined || lambda === nil) ? self.$$is_lambda : lambda;
        if (is_lambda) {
          return self.$$parameters;
        } else {
          var result = [], i, length;

          for (i = 0, length = self.$$parameters.length; i < length; i++) {
            var parameter = self.$$parameters[i];

            if (parameter[0] === 'req') {
              // required arguments always have name
              parameter = parameter.length > 1 ? ['opt', parameter[1]] : ['opt'];
            }

            result.push(parameter);
          }

          return result;
        }
      } else {
        return [];
      }
    }
  end

  def curry(arity = undefined)
    %x{
      if (arity === undefined) {
        arity = self.length;
      }
      else {
        arity = Opal.coerce_to_or_raise(arity, Opal.Integer, "to_int");
        if (self.$$is_lambda && arity !== self.length) {
          #{::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arity`} for #{`self.length`})"}
        }
      }

      function curried () {
        var args = $slice(arguments),
            length = args.length,
            result;

        if (length > arity && self.$$is_lambda && !self.$$is_curried) {
          #{::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`length`} for #{`arity`})"}
        }

        if (length >= arity) {
          return self.$call.apply(self, args);
        }

        result = function () {
          return curried.apply(null, [...args, ...$slice(arguments)]);
        }
        result.$$is_lambda = self.$$is_lambda;
        result.$$is_curried = true;

        return result;
      };

      curried.$$is_lambda = self.$$is_lambda;
      curried.$$is_curried = true;
      return curried;
    }
  end

  # CRuby's Proc#== is the *block* identity: dup/clone copies are equal to
  # their original, two separate literals are not (the wrapper functions
  # all delegate to the same original body, so compare through it).
  def ==(other)
    return false unless ::Proc === other

    %x{
      return ((self.$$original_proc || self) ===
              (other.$$original_proc || other));
    }
  end

  alias eql? ==

  def dup
    copy = `$proc_copy(self.$$original_proc || self, self.$$class)`
    copy.copy_instance_variables(self)
    copy.initialize_dup(self)
    copy
  end

  def clone
    copy = `$proc_copy(self.$$original_proc || self, self.$$class)`
    copy.copy_instance_variables(self)
    copy.copy_singleton_methods(self)
    copy.initialize_clone(self)
    copy.freeze if frozen?
    copy
  end

  # CRuby 4 prints '#<Proc:0x<hex> file:line (lambda)>', with the Symbol
  # procs' '(&:name)' marker glued to the address; BINARY tagged.
  def to_s
    desc = if (loc = source_location)
      " #{loc[0]}:#{loc[1]}"
    else
      ''
    end
    tag = lambda? ? ' (lambda)' : ''
    "#<Proc:0x#{__id__.to_s(16)}#{`self.$$desc || ''`}#{desc}#{tag}>".b
  end

  alias inspect to_s

  alias === call
  alias yield call
  alias [] call
end
