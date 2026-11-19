# use_strict: true
# backtick_javascript: true

class ::Boolean < `Boolean`
  `Opal.prop(self.$$prototype, '$$is_boolean', true)`

  %x{
    var properties = ['$$class', '$$meta'];

    for (var i = 0; i < properties.length; i++) {
      Object.defineProperty(self.$$prototype, properties[i], {
        configurable: true,
        enumerable: false,
        get: function() {
          return this == true  ? Opal.TrueClass :
                 this == false ? Opal.FalseClass :
                                 Opal.Boolean;
        }
      });
    }

    Object.defineProperty(self.$$prototype, "$$id", {
      configurable: true,
      enumerable: false,
      get: function() {
        return this == true  ? 2 :
               this == false ? 0 :
                               nil;
      }
    });
  }

  class << self
    def allocate
      ::Kernel.raise ::TypeError, "allocator undefined for #{name}"
    end

    undef :new
  end

  def __id__
    `self.valueOf() ? 2 : 0`
  end

  def !
    `self != true`
  end

  def &(other)
    `(self == true) ? (other !== false && other !== nil) : false`
  end

  def |(other)
    `(self == true) ? true : (other !== false && other !== nil)`
  end

  def ^(other)
    `(self == true) ? (other === false || other === nil) : (other !== false && other !== nil)`
  end

  # CRuby's FalseClass#^ is defined from the SAME C function false_or as
  # FalseClass#| (TrueClass#^ is the separate true_xor), and the alias pin
  # false.method(:^) == false.method(:|) pins that identity. Primitive
  # Method lookups resolve slots off Boolean.prototype - Opal's
  # TrueClass/FalseClass branches aren't on a boolean primitive's JS
  # chain - so the closest Opal can model is the one receiver-aware body
  # above (whose false case already answers |'s semantics) stamped as an
  # alias of | the way Opal.alias records one. UnboundMethod/Method#==
  # resolve through $$alias_of; dispatch never unwraps, so the semantics
  # stay per-receiver.
  %x{
    var boolean_proto = self.$$prototype;
    boolean_proto['$^'].$$alias_of = boolean_proto['$|'];
  }

  def ==(other)
    `(self == true) === other.valueOf()`
  end

  def singleton_class
    `self.$$meta`
  end

  def to_s
    `(self == true) ? 'true' : 'false'`
  end

  def dup
    self
  end

  def clone(freeze: true)
    self
  end

  # See: https://github.com/opal/opal/issues/2230
  #
  # This is a hack that allows you to add methods to TrueClass and FalseClass.
  # Do note, that while true and false have a correct $$class (it's either
  # TrueClass or FalseClass), their prototype is `Boolean.$$prototype`, which
  # basically means that when calling `true.something` we actually call
  # `Boolean#something` instead of `TrueClass#something`. So using
  # method_missing we dispatch it to `TrueClass/FalseClass#something` correctly.
  #
  # The downside is that a correct implementation would also allow us to override
  # the methods defined on Boolean, but our implementation doesn't allow that,
  # unless you define them on Boolean and not on TrueClass/FalseClass.
  def method_missing(method, *args, &block)
    `var body = self.$$class.$$prototype[Opal.jsid(#{method})]`
    super unless `body !== undefined && !body.$$stub`
    `Opal.send(self, body, #{args}, #{block})`
  end

  def respond_to_missing?(method, _include_all = false)
    `var body = self.$$class.$$prototype[Opal.jsid(#{method})]`
    `body !== undefined && !body.$$stub`
  end

  alias eql? ==
  alias equal? ==
  alias inspect to_s
  alias object_id __id__
end

class ::TrueClass < ::Boolean; end
class ::FalseClass < ::Boolean; end
