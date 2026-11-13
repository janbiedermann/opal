# helpers: each_ivar
# backtick_javascript: true

%x{
  // an alias wraps its original body; two methods are the same method when
  // their original bodies are the same function
  function resolve_method_body(body) {
    while (body.$$alias_of) body = body.$$alias_of;
    return body;
  }

  // CRuby's Method/UnboundMethod are C structs: their internals are not
  // instance variables, so only the user's own ivars are listed (and the
  // dup/clone copy inherits exactly those through the shared machinery).
  function method_ivars(self, skip) {
    var result = [];
    Opal.each_ivar(self, function (name) {
      if (name[name.length - 1] === '$') { name = name.slice(0, name.length - 1); }
      if (!skip.includes(name)) { result.push('@' + name); }
    });
    return result;
  }
}

class ::Method
  attr_reader :owner, :receiver, :name

  def instance_variables
    `method_ivars(self, ['receiver', 'owner', 'name', 'method'])`
  end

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

  # The name of the method definition this body came from. Aliases and
  # define_method(name, Method/UnboundMethod) share a body through the
  # $$alias_of wrapper chain, and the wrapper carries the definition-site
  # name (Opal.alias stamps it); a plain slot falls back to its own name,
  # which for a def or attr *is* the definition name.
  def original_name
    %x{
      var on = #{@method}.$$original_name;
      return on === undefined ? #{@name} : on;
    }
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

    # same receiver object and the same original definition (aliases included)
    receiver.equal?(other.receiver) &&
      `resolve_method_body(#{@method}) === resolve_method_body(#{other.instance_variable_get(:@method)})`
  end

  alias eql? ==

  # As UnboundMethod#hash: CRuby hashes the underlying definition so that
  # methods that are eql? share a hash (aliases unwrapped, as in #==); a
  # bound Method also folds in the receiver, unlike the unbound one.
  def hash
    [`resolve_method_body(#{@method})`.__id__, @receiver.__id__].hash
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
    # CRuby 4 marks the definition-site name in parentheses right after
    # the looked-up name, but only when the two differ
    annotation = @name == original_name ? '' : "(#{original_name})"
    "#<#{self.class}: #{@receiver.class}##{@name}#{annotation} (defined in #{@owner} in #{source_location.join(':')})>"
  end

  # CRuby aliases to_s to this format.
  alias to_s inspect

  alias [] call
  alias === call
end

class ::UnboundMethod
  attr_reader :source, :owner, :name

  # As Method#instance_variables: the internals are not instance variables
  # (CRuby's are C struct slots), so only the user's own show.
  def instance_variables
    `method_ivars(self, ['source', 'owner', 'name', 'method'])`
  end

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

  # As Method#original_name: the definition-site name of the body this
  # unbound method was taken from.
  def original_name
    %x{
      var on = #{@method}.$$original_name;
      return on === undefined ? #{@name} : on;
    }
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

    # CRuby compares the underlying method definition: where the method was
    # looked up from (source) and the found owner do not matter - the same
    # parent method reached through two subclasses, or through inclusion or
    # extension, is one definition; so is an alias, whose wrapper unwraps to
    # the original body - while two separate definitions with identical bodies
    # stay the separate function objects they are.
    `resolve_method_body(#{@method}) === resolve_method_body(#{other.instance_variable_get(:@method)})`
  end

  alias eql? ==

  # CRuby hashes the underlying definition, so UMs that are eql? share a
  # hash - the wrapper objects' identity hash cannot give that, and the
  # body's own __id__ is one per definition (aliases unwrapped, as in #==).
  def hash
    `resolve_method_body(#{@method})`.__id__
  end

  def inspect
    # As Method#inspect: the definition-site name in parentheses when it
    # differs from the looked-up one.
    annotation = @name == original_name ? '' : "(#{original_name})"
    "#<#{self.class}: #{@source}##{@name}#{annotation} (defined in #{@owner} in #{source_location.join(':')})>"
  end

  # CRuby aliases to_s to this format.
  alias to_s inspect
end
