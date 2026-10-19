# backtick_javascript: true

class ::Binding
  %x{
    // CRuby's Binding keeps its internals (the eval closure, the variable
    // table, the receiver and the location) in C-struct slots, invisible
    // to #instance_variables; Opal models them as ivars, so hide them the
    // way Method/UnboundMethod hide theirs.
    function binding_ivars(self) {
      var skip = ['jseval', 'scope_variables', 'receiver', 'source_location',
                  'implicit_parameters', 'hidden_locals', 'kwarg_renames', 'irb_vars'];
      var result = [];
      Opal.each_ivar(self, function (name) {
        if (name[name.length - 1] === '$') { name = name.slice(0, name.length - 1); }
        if (!skip.includes(name)) { result.push('@' + name); }
      });
      return result;
    }

    // A keyword argument named a JavaScript reserved word (def m(if:))
    // compiles its slot as `if$` (JsReservedWords); the compiler hands
    // such a def's bindings a Ruby-name -> JS-slot map (kwarg_renames,
    // only when the def has those kwargs). The string-eval bridge reads
    // through it: plain eval("if") would be a SyntaxError, which the
    // local_variable_* methods would report as a NameError.
    function $kwarg_slot(self, name) {
      var map = self.kwarg_renames;
      if (map && Object.hasOwn(map, name)) return map[name];
      return name;
    }
  }

  def instance_variables
    `binding_ivars(self)`
  end

  # @private
  def initialize(jseval, scope_variables = [], receiver = undefined, source_location = nil, implicit_parameters = nil, hidden_locals = nil, kwarg_renames = nil, irb_vars: nil)
    @jseval, @scope_variables, @receiver, @source_location = \
      jseval, scope_variables, receiver, source_location
    @implicit_parameters = implicit_parameters
    @hidden_locals = hidden_locals
    @kwarg_renames = kwarg_renames
    @irb_vars = irb_vars

    receiver = js_eval('self') if `typeof receiver === "undefined"`
  end

  # @api private
  # Set on TOPLEVEL_BINDING: an eval through this binding compiles with the
  # compiler's irb: option, whose locals live in Opal.irb_vars and therefore
  # persist across evals - the semantics irb.rb has (and that Kernel#eval
  # and the local_variable_* methods below follow this flag).
  attr_reader :irb_vars

  def js_eval(*args)
    if @jseval
      args.map! { |arg| `(typeof arg === "object" && arg.$$is_string)` ? `arg.toString()` : arg }
      @jseval.call(*args)
    else
      ::Kernel.raise 'Evaluation on a Proc#binding is not supported'
    end
  end

  # CRuby checks the name of every local_variable_* and implicit_parameter_*
  # call before anything else: a Symbol or String passes (Symbol is String
  # here), an object answering to_str is converted, and the rest raise
  # TypeError with CRuby's own message.
  # @private
  def check_variable_name(name)
    return name if `typeof name === "string"`
    if name.respond_to?(:to_str)
      name = name.to_str
      return name if `typeof name === "string"`
    end
    ::Kernel.raise ::TypeError, "#{name.nil? ? 'nil' : name} is not a symbol nor a string"
  end

  # Implicit parameters (it, _1.._9) live in the frame but outside CRuby's
  # local-variable view: a numbered parameter is rejected by every
  # local_variable_* call, while :it reads as undefined (get raises, defined?
  # answers false) and a set is accepted without touching the it-parameter.
  # @private
  def hidden_local?(name)
    @hidden_locals && @hidden_locals.include?(name)
  end

  # @private
  def numbered_local?(name)
    !!/\A_[1-9]\z/.match(name)
  end

  def local_variable_get(symbol)
    symbol = check_variable_name(symbol)
    if hidden_local?(symbol)
      if numbered_local?(symbol)
        ::Kernel.raise ::NameError, "numbered parameter '#{symbol}' is not a local variable"
      end
      ::Kernel.raise ::NameError, "local variable '#{symbol}' is not defined for #{inspect}"
    end
    if @irb_vars
      name = symbol.to_s
      unless `Object.prototype.hasOwnProperty.call(Opal.irb_vars || {}, name)`
        ::Kernel.raise ::NameError, "local variable `#{symbol}' is not defined for #{inspect}"
      end
      return `Opal.irb_vars[name]`
    end
    begin
      js_eval(`$kwarg_slot(self, symbol)`)
    rescue ::Exception
      ::Kernel.raise ::NameError, "local variable `#{symbol}' is not defined for #{inspect}"
    end
  end

  def local_variable_set(symbol, value)
    symbol = check_variable_name(symbol)
    if hidden_local?(symbol)
      if numbered_local?(symbol)
        ::Kernel.raise ::NameError, "numbered parameter '#{symbol}' is not a local variable"
      end
      return value
    end
    if @irb_vars
      %x{
        if (!Opal.irb_vars) { Opal.irb_vars = {}; }
        Opal.irb_vars[#{symbol.to_s}] = #{value};
      }
      return value
    end
    `Opal.Binding.tmp_value = value`
    slot = `$kwarg_slot(self, symbol)`
    js_eval("#{slot} = Opal.Binding.tmp_value")
    `delete Opal.Binding.tmp_value`
    value
  end

  def local_variables
    return `Object.keys(Opal.irb_vars || {})` if @irb_vars
    return @scope_variables - @hidden_locals if @hidden_locals
    @scope_variables
  end

  def local_variable_defined?(value)
    value = check_variable_name(value)
    if hidden_local?(value)
      if numbered_local?(value)
        ::Kernel.raise ::NameError, "numbered parameter '#{value}' is not a local variable"
      end
      return false
    end
    return `Object.prototype.hasOwnProperty.call(Opal.irb_vars || {}, #{value.to_s})` if @irb_vars
    @scope_variables.include?(value)
  end

  # The names the implicit parameters of a scope answer: :it when the
  # scope uses it, and every numbered parameter up to the highest one
  # it references. The compiler records this scope's own ones beside
  # the scope_variables chain (which carries the parents' too); code
  # compiled without that list falls back to the recorded names.
  def implicit_parameters
    names = @implicit_parameters || @scope_variables
    params = []
    params << :it if names.include?('it')
    max = 0
    names.each do |name|
      if (match = /\A_(\d)\z/.match(name)) && match[1].to_i > max
        max = match[1].to_i
      end
    end
    (1..max).each { |n| params << :"_#{n}" }
    params
  end

  def implicit_parameter_get(name)
    name = check_implicit_parameter_name(name)
    unless implicit_parameters.include?(name)
      ::Kernel.raise ::NameError, "implicit parameter '#{name}' is not defined for #{inspect}"
    end
    value = js_eval(name)
    return nil if `value === undefined`
    value
  end

  def implicit_parameter_defined?(name)
    implicit_parameters.include?(check_implicit_parameter_name(name))
  end

  # @private
  def check_implicit_parameter_name(name)
    name = check_variable_name(name)
    unless /\A(it|_[1-9])\z/.match(name)
      ::Kernel.raise ::NameError, "'#{name}' is not an implicit parameter"
    end
    name
  end

  def eval(str, file = nil, line = nil)
    return receiver if str == 'self'

    ::Kernel.eval(str, self, file, line)
  end

  attr_reader :receiver, :source_location
end

module ::Kernel
  def binding
    ::Kernel.raise ::NotImplementedError, "Opal doesn't support dynamic calls to binding"
  end
end

TOPLEVEL_BINDING = ::Binding.new(
  %x{
    function(js) {
      return (new Function("self", "return " + js))(self);
    }
  },
  [], self, ['<main>', 0],
  irb_vars: true
)

# CRuby's Kernel#local_variables answers the current binding's visible
# local-variable table (the hidden implicit params stay out, as in CRuby).
module ::Kernel
  def local_variables
    binding.local_variables
  end
end

# CRuby's Kernel#binding/#local_variables have public singletons on the
# Kernel module; corelib/kernel.rb's kernel_fun names them but this file
# loads after it, so the copies land here.
%x{ Opal.kernel_function('binding') }
%x{ Opal.kernel_function('local_variables') }
