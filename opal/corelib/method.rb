# backtick_javascript: true

%x{
  // an alias wraps its original body; two methods are the same method when
  // their original bodies are the same function
  function resolve_method_body(body) {
    while (body.$$alias_of) body = body.$$alias_of;
    return body;
  }
}

class ::Method
  attr_reader :owner, :receiver, :name

  def initialize(receiver, owner, method, name)
    @receiver = receiver
    @owner    = owner
    @name     = name
    @method   = method
  end

  def arity
    @method.arity
  end

  def parameters
    `#{@method}.$$parameters`
  end

  def source_location
    `#{@method}.$$source_location` || ['(eval)', 0]
  end

  def comments
    `#{@method}.$$comments` || []
  end

  def call(*args, &block)
    %x{
      #{@method}.$$p = block;

      return #{@method}.apply(#{@receiver}, args);
    }
  end

  def curry(arity = undefined)
    @method.curry(arity)
  end

  def >>(other)
    @method >> other
  end

  def <<(other)
    @method << other
  end

  def unbind
    ::UnboundMethod.new(@receiver.class, @owner, @method, @name)
  end

  def ==(other)
    return false unless ::Method === other

    # same receiver object, same defining module or class, and the same
    # original definition (aliases included)
    receiver.equal?(other.receiver) && owner == other.owner &&
      `resolve_method_body(#{@method}) === resolve_method_body(#{other.instance_variable_get(:@method)})`
  end

  def to_proc
    %x{
      var proc = self.$call.bind(self);
      proc.$$unbound = #{@method};
      proc.$$is_lambda = true;
      proc.$$arity = #{@method}.$$arity == null ? #{@method}.length : #{@method}.$$arity;
      proc.$$parameters = #{@method}.$$parameters;
      return proc;
    }
  end

  def inspect
    "#<#{self.class}: #{@receiver.class}##{@name} (defined in #{@owner} in #{source_location.join(':')})>"
  end

  alias [] call
  alias === call
end

class ::UnboundMethod
  attr_reader :source, :owner, :name

  def initialize(source, owner, method, name)
    @source = source
    @owner  = owner
    @method = method
    @name   = name
    `self.$$method = method`
  end

  def arity
    @method.arity
  end

  def parameters
    `#{@method}.$$parameters`
  end

  def source_location
    `#{@method}.$$source_location` || ['(eval)', 0]
  end

  def comments
    `#{@method}.$$comments` || []
  end

  def bind(object)
    %x{
      if (#{@owner}.$$is_module || Opal.is_a(#{object}, #{@owner})) {
        return #{::Method.new(object, @owner, @method, @name)};
      }
      else {
        #{::Kernel.raise ::TypeError, "can't bind singleton method to a different class (expected #{object}.kind_of?(#{@owner} to be true)"};
      }
    }
  end

  def bind_call(object, *args, &block)
    bind(object).call(*args, &block)
  end

  def ==(other)
    return false unless ::UnboundMethod === other

    # defined in the same class or module from the same original definition
    source == other.source && owner == other.owner &&
      `resolve_method_body(#{@method}) === resolve_method_body(#{other.instance_variable_get(:@method)})`
  end

  def inspect
    "#<#{self.class}: #{@source}##{@name} (defined in #{@owner} in #{source_location.join(':')})>"
  end
end
