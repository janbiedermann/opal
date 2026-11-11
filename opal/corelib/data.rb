# backtick_javascript: true

# Data.define(:a, :b) builds an immutable value class: CRuby 3.2+'s Data,
# a Struct-shaped sibling without the mutability. Instances freeze
# themselves in #initialize; marshaling is Struct's `S` form, so the
# Marshal::ReadBuffer's read_struct handles the load side unchanged.
class ::Data
  class << self
    def define(*args, &block)
      # Symbols are Strings here: the member arrives as its identifier text,
      # and the same member shape is what the accessors and #members answer.
      members = args.map do |member|
        unless member.is_a?(::String) && member.match(/\A[a-z_][A-Za-z0-9_]*\z/)
          ::Kernel.raise ::TypeError, "invalid data member #{member.inspect}"
        end
        member
      end

      data_class = ::Class.new(self)
      data_class.instance_variable_set(:@data_members, members)

      members.each do |member|
        data_class.send(:define_method, member) do
          instance_variable_get("@#{member}")
        end
      end

      data_class.extend(DataClassMethods)

      data_class.module_eval(&block) if block
      data_class
    end
  end

  # the class-level protocol every Data class gets (extend makes these
  # singleton methods, inherited by subclasses of the data class); a plain
  # def, because a define_method block cannot carry **kwargs parameters
  module DataClassMethods
    def members
      members = instance_variable_get(:@data_members)
      unless members
        # a subclass of a Data class (Class.new(Measure)) shares its
        # superclass's member list: the ivar only sits on the defined class
        superclass = self.superclass
        members = superclass.respond_to?(:members) ? superclass.members : []
        instance_variable_set(:@data_members, members)
      end
      members
    end

    # .new turns positional arguments into keywords BEFORE #initialize
    # (pinned by the "called with keyword arguments when given positional
    # arguments" specs): an overridden #initialize sees the keyword form.
    def new(*args, **kwargs, &block)
      if kwargs.empty?
        member_list = self.members
        if args.length > member_list.length
          ::Kernel.raise ::ArgumentError,
            "wrong number of arguments (given #{args.length}, expected 0..#{member_list.length})"
        end
        kwargs = {}
        member_list.each_with_index do |member, idx|
          kwargs[member] = args[idx] if idx < args.length
        end
        args = []
      end
      instance = allocate
      instance.initialize(*args, **kwargs, &block)
      instance
    end

    def [](*args, **kwargs, &block)
      new(*args, **kwargs, &block)
    end
  end

  def initialize(*args, **kwargs)
    unless args.empty?
      ::Kernel.raise ::ArgumentError,
        "wrong number of arguments (given #{args.length + kwargs.length}, expected 0)"
    end

    keys = []
    kwargs.each_key do |key|
      if key.is_a?(::String)
        keys << key
      elsif key.respond_to?(:to_str)
        converted = key.to_str
        unless converted.is_a?(::String)
          ::Kernel.raise ::TypeError, "can't convert #{key.class} into String"
        end
        keys << converted
      else
        ::Kernel.raise ::TypeError, "#{key.inspect} is not a symbol nor a string"
      end
    end

    members = self.class.members

    unknown = keys - members
    unless unknown.empty?
      # Opal cannot tell a written Symbol from a String, so the keyword name
      # always takes the symbol spelling the specs probe with
      ::Kernel.raise ::ArgumentError, "unknown keyword: :#{unknown.first}"
    end

    missing = members - keys
    unless missing.empty?
      list = missing.map { |member| ":#{member}" }.join(', ')
      ::Kernel.raise ::ArgumentError, "missing keyword#{'s' if missing.length > 1}: #{list}"
    end

    keys.each do |key|
      instance_variable_set("@#{key}", kwargs[key])
    end

    freeze
  end

  def members
    self.class.members
  end

  def deconstruct
    self.class.members.map { |member| instance_variable_get("@#{member}") }
  end

  def deconstruct_keys(keys)
    return to_h if keys.nil?
    unless keys.is_a?(::Array)
      ::Kernel.raise ::TypeError, "wrong type of argument, expected Array or nil"
    end

    members = self.class.members
    return {} if keys.length > members.length

    result = {}
    keys.each do |key|
      unless key.is_a?(::String)
        if key.respond_to?(:to_str)
          converted = key.to_str
          unless converted.is_a?(::String)
            ::Kernel.raise ::TypeError, "can't convert #{key.class} into String"
          end
          key = converted
        else
          ::Kernel.raise ::TypeError, "#{key.inspect} is not a symbol nor a string"
        end
      end
      # the walk stops at the first key that is not an unclaimed member
      break unless members.include?(key) && !result.has_key?(key)
      result[key] = instance_variable_get("@#{key}")
    end
    result
  end

  def to_h(&block)
    members = self.class.members
    unless block_given?
      result = {}
      members.each do |member|
        result[member] = instance_variable_get("@#{member}")
      end
      return result
    end

    # CRuby yields the key and the value as two arguments and validates the
    # block's return shape (Array#to_h(&block) hands over the whole pair)
    result = {}
    members.each_with_index do |member, index|
      pair = yield(member, instance_variable_get("@#{member}"))
      # CRuby coerces the block's result through to_ary before the length check
      if !pair.is_a?(::Array) && pair.respond_to?(:to_ary)
        converted = pair.to_ary
        pair = converted if converted.is_a?(::Array)
      end
      unless pair.is_a?(::Array)
        ::Kernel.raise ::TypeError, "wrong element type #{pair.class} at #{index} (expected array)"
      end
      unless pair.length == 2
        ::Kernel.raise ::ArgumentError,
          "element has wrong array length at #{index} (expected 2, but was #{pair.length})"
      end
      result[pair[0]] = pair[1]
    end
    result
  end

  # == and eql? answer only for the very same class: a subclass instance is
  # a different kind of value; a pair already being compared answers true,
  # which is how CRuby's recursion guard closes the cyclic specs
  @@recursive_pairs = []

  def ==(other)
    return false unless other.class.equal?(self.class)
    return true if other.equal?(self)

    pairs = @@recursive_pairs
    pairs.each { |x, y| return true if x.equal?(self) && y.equal?(other) }
    pairs.push([self, other])
    begin
      members_equal?(other) { |a, b| a == b }
    ensure
      pairs.pop
    end
  end

  def eql?(other)
    return false unless other.class.equal?(self.class)
    return true if other.equal?(self)

    pairs = @@recursive_pairs
    pairs.each { |x, y| return true if x.equal?(self) && y.equal?(other) }
    pairs.push([self, other])
    begin
      members_equal?(other) { |a, b| a.eql?(b) }
    ensure
      pairs.pop
    end
  end

  private def members_equal?(other)
    self.class.members.all? do |member|
      yield(instance_variable_get("@#{member}"), other.instance_variable_get("@#{member}"))
    end
  end

  def hash
    [self.class, *self.class.members.map { |member| instance_variable_get("@#{member}") }].hash
  end

  # the copy skips .new (pinned by the "does not depend on the Data.new
  # method" spec) but runs #initialize, a subclass override and all
  def with(*args, **kwargs)
    unless args.empty?
      ::Kernel.raise ::ArgumentError, "wrong number of arguments (given #{args.length}, expected 0)"
    end

    members = self.class.members

    unless kwargs.all? { |key, _| members.include?(key) }
      unknown = kwargs.keys.find { |key| !members.include?(key) }
      ::Kernel.raise ::ArgumentError, "unknown keyword: :#{unknown}"
    end

    return self if kwargs.empty?

    merged = to_h
    kwargs.each { |key, value| merged[key] = value }

    copy = self.class.allocate
    copy.initialize(**merged)
    copy
  end

  # `#<data Measure amount=42, unit="km">`; an anonymous class simply drops
  # the name, and an element already being rendered answers `:...` inside
  # the marker. The class name is the permanent one: an overridden self.name
  # never reaches this rendering.
  # the objects currently being rendered (a cycle answers `:...`); a plain
  # array, because Thread need not be loaded for #to_s to run
  @@data_inspect_stack = []

  def to_s
    ids = @@data_inspect_stack
    # identity, not ==: Array#include? would send #== down the cycle
    marker = object_id

    if ids.include?(marker)
      name = `#{::Module.instance_method(:name).bind(self.class).call()}`
      return "#<data #{name || self.class.inspect}:...>"
    end

    ids.push(marker)
    begin
      name = `#{::Module.instance_method(:name).bind(self.class).call()}`
      # a path through an anonymous container ("#<Class:0x…>::Foo") is not a
      # name: CRuby's rendering drops it like the anonymous class itself
      name = nil if name&.start_with?('#<')
      parts = self.class.members.map do |member|
        "#{member}=#{instance_variable_get("@#{member}").inspect}"
      end
      "#<data #{name ? "#{name} " : ''}#{parts.join(', ')}>"
    ensure
      ids.pop
    end
  end

  alias inspect to_s

  # Marshal's Struct form: the class name's PERMANENT name (an overridden
  # self.name must not steer the load side), then member/value pairs.
  def __marshal__(buffer)
    buffer.save_link(self)

    name = `#{::Module.instance_method(:name).bind(self.class).call()}`
    if name.nil?
      ::Kernel.raise ::TypeError, "can't dump anonymous class"
    end

    buffer.append('S')
    buffer.append_symbol(name)
    buffer.write_fixnum(self.class.members.length)
    self.class.members.each do |member|
      buffer.append_symbol(member)
      buffer.write(instance_variable_get("@#{member}"))
    end
  end
end
