# helpers: each_ivar
# backtick_javascript: true

%x{
  // an alias wraps its original body; two methods are the same method when
  // their original bodies are the same function
  function resolve_method_body(body) {
    while (body.$$alias_of) body = body.$$alias_of;
    return body;
  }

  // CRuby's super_method walks the ancestors starting strictly after the
  // position of *this definition*. Aliases search by the original slot
  // name and start at the position of the body they were made from - CRuby
  // alias entries share the original definition for the super walk.
  function method_super_lookup(chain, name, method, owner) {
    var body = resolve_method_body(method);
    // a visibility-command clone's DEFINITION is live: compare by what it
    // dispatches to NOW (the CRuby clone references the original entry,
    // and a redefinition at the home replaces the definition both share)
    if (method.$$vis_clone) {
      var live = Opal.visibility_clone_body(method.$$vis_clone[0], method.$$vis_clone[1]);
      if (live !== undefined) body = resolve_method_body(live);
    }
    var sname = method.$$source_name !== undefined ? method.$$source_name : name;
    var jsid = Opal.jsid(sname);
    var i, proto, slot, pos = -1;

    for (i = 0; i < chain.length; i++) {
      proto = chain[i].$$prototype;
      if (!proto || !Object.hasOwn(proto, jsid)) continue;
      slot = proto[jsid];
      if (slot === body || (slot && slot.$$alias_of === body)) { pos = i; break; }
    }
    if (pos === -1) pos = chain.indexOf(owner);

    for (i = pos + 1; i < chain.length; i++) {
      proto = chain[i].$$prototype;
      if (!proto || !Object.hasOwn(proto, jsid)) continue;
      slot = proto[jsid];
      if (typeof slot === 'function' && !slot.$$stub) {
        // CRuby walks by method DEFINITION identity: the visibility
        // command's clone shares the original entry's def, so the walk
        // skips every entry carrying the SAME body (the InheritedMethods
        // super_method pins answer A, past both the clone and its home).
        if (resolve_method_body(slot) === body) continue;
        return [chain[i], slot];
      }
    }
    return null;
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
    # the $$parameters metadata only lives under -A (def.mjs gates it); an
    # exe/stdlib consumer compiled without -A gets CRuby's empty-list shape
    # rather than a dying undefined (stdlib/fileutils' OPT_TABLE walk)
    `#{@method}.$$parameters || []`
  end

  def source_location
    `#{@method}.$$source_location` || nil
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

  # The method that would be called by super from this one: the next slot
  # for the name in the receiver's ancestors, strictly above this
  # definition's position in the chain (nil when none).
  def super_method
    %x{
      var recv = #{@receiver};
      var chain = recv.$$meta ? Opal.ancestors(recv.$$meta) : Opal.ancestors(recv.$class());
      var found = method_super_lookup(chain, #{@name}, #{@method}, #{@owner});
      if (found === null) return nil;
      // Opal.Method.$new from JS: naming the JS locals inside #{} would
      // parse them as Ruby method calls
      return Opal.Method.$new(#{@receiver}, found[0], found[1], #{@name});
    }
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
      // CRuby's Proc#source_location answers the method's own location -
      // but nil for C-implemented core methods. Opal's corelib/runtime
      // carries those methods in Ruby, tagged '<internal:...>'; treat that
      // tag as the builtin marker and skip it, exactly as CRuby's nil does.
      var msl = #{@method}.$$source_location;
      if (msl && !/^</.test(String(msl[0]))) proc.$$source_location = msl;
      // CRuby's Proc#refined refuses a Method proc: no Ruby block to run
      // with refinements ($$refine_forbidden, see corelib/proc.rb)
      proc.$$refine_forbidden = true;
      return proc;
    }
  end

  def inspect
    # CRuby 4 marks the definition-site name in parentheses right after
    # the looked-up name, but only when the two differ
    annotation = @name == original_name ? '' : "(#{original_name})"
    "#<#{self.class}: #{@receiver.class}##{@name}#{annotation} (defined in #{@owner} in #{(source_location || ['(unknown)', 0]).join(':')})>"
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
    `#{@method}.$$parameters || []`
  end

  def source_location
    `#{@method}.$$source_location` || nil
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

  # As Method#super_method: the next slot above this definition's position
  # in the @source chain.
  def super_method
    %x{
      var found = method_super_lookup(Opal.ancestors(#{@source}), #{@name}, #{@method}, #{@owner});
      if (found === null) return nil;
      // Opal.UnboundMethod.$new from JS (see Method#super_method)
      return Opal.UnboundMethod.$new(#{@source}, found[0], found[1], #{@name});
    }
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
    "#<#{self.class}: #{@source}##{@name}#{annotation} (defined in #{@owner} in #{(source_location || ['(unknown)', 0]).join(':')})>"
  end

  # CRuby aliases to_s to this format.
  alias to_s inspect
end
