# backtick_javascript: true
# use_strict: true

require 'corelib/module'

class ::Class
  def self.new(superclass = Object, &block)
    %x{
      if (!superclass.$$is_class) {
        throw Opal.TypeError.$new("superclass must be an instance of Class (given an instance of " + (superclass.$$class && superclass.$$class.$$name || typeof superclass) + ")");
      }

      var klass = Opal.allocate_class(nil, superclass);
      superclass.$inherited(klass);
      #{`klass`.class_exec(self, &block) if block_given?}
      return klass;
    }
  end

  def allocate
    %x{
      var obj = new self.$$constructor();
      // (the per-class live-instance list ObjectSpace.each_object walks;
      // WeakRef entries and boot's live_registry drop collected objects)
      if (Object.isExtensible(self)) {
        var live = self.$$live || (self.$$live = []);
        var ref = new WeakRef(obj);
        live.push(ref);
        try { Opal.live_registry.register(obj, { k: self, r: ref }, obj); } catch {}
      }
      return obj;
    }
  end

  def clone(freeze: nil)
    unless freeze.nil? || freeze == true || freeze == false
      raise ArgumentError, "unexpected value for freeze: #{::Opal.class_name_of(freeze)}"
    end

    copy = `Opal.allocate_class(nil, self.$$super)`
    copy.copy_instance_variables(self)
    copy.copy_singleton_methods(self)
    copy.initialize_clone(self, freeze: freeze)

    if freeze == true || (freeze.nil? && frozen?)
      copy.freeze
    end

    copy
  end

  def dup
    copy = `Opal.allocate_class(nil, self.$$super)`

    copy.copy_instance_variables(self)
    copy.initialize_dup(self)

    copy
  end

  def descendants
    %x{
      const subclasses = self.$subclasses();
      const result = subclasses.slice(0);
      for (let i = 0; i < subclasses.length; i++) {
        const below = subclasses[i].$descendants();
        for (let j = 0; j < below.length; j++) result.push(below[j]);
      }
      return result;
    }
  end

  def inherited(cls)
  end

  def new(*args, &block)
    %x{
      var object = #{allocate};
      Opal.send(object, object.$initialize, args, block);
      return object;
    }
  end

  def subclasses
    %x{
      var i, subclass, out = [];
      for (i = 0; i < self.$$subclasses.length; i++) {
        subclass = self.$$subclasses[i].deref();
        if (subclass !== undefined) {
          out.push(subclass);
        }
      }
      return out;
    }
  end

  def superclass
    `self.$$super || nil`
  end

  def to_s
    %x{
      var singleton_of = self.$$singleton_of;

      if (singleton_of && singleton_of.$$is_a_module) {
        // (CRuby nests the attached object's own rendering, so an anonymous
        // class gives "#<Class:#<Class:0x...>>" and its singleton nests again)
        var nm = #{`singleton_of`.name};
        if (nm === nil || nm === undefined) nm = #{`singleton_of`.to_s};
        return "#<Class:" + nm + ">";
      }
      else if (singleton_of) {
        // a singleton class created from an object: "#<Class:#<Klass:0x...>>",
        // with an anonymous class named by its own to_s
        return #{"#<Class:#<#{`singleton_of.$$class`.to_s}:0x#{`Opal.id(singleton_of)`.to_s(16)}>>"};
      }

      return #{super()};
    }
  end

  def attached_object
    %x{
      if (self.$$singleton_of != null) {
        return self.$$singleton_of;
      }
      else {
        #{::Kernel.raise ::TypeError, "`#{self}' is not a singleton class"}
      }
    }
  end

  alias inspect to_s

  # CRuby removes the module_function entry point from classes entirely
  # (the direct call answers NoMethodError; only a bind to the Module method
  # reaches the "must be called for modules" guard). The include/extend/prepend
  # hooks are undef_method'd the same way: the stub entries hide Module's in
  # the lists AND answer the direct call as NoMethodError (the hook specs'
  # "on Class is undefined" examples).
  undef module_function
  undef_method :append_features, :extend_object, :prepend_features
end
