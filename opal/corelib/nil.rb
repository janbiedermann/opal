# backtick_javascript: true
# use_strict: true

class ::NilClass
  `self.$$prototype.$$meta = #{self}`

  class << self
    def allocate
      ::Kernel.raise ::TypeError, "allocator undefined for #{name}"
    end

    undef :new
  end

  def !
    true
  end

  def &(other)
    false
  end

  def |(other)
    `other !== false && other !== nil`
  end

  # NilClass#^ is a real alias in CRuby, not a copy of the body (the
  # instance_method equality pin sees one definition).
  alias ^ |

  def ==(other)
    `other === nil`
  end

  # CRuby 3.0+ removed Object#=~ but gave nil its own: matching anything
  # answers nil (and `nil !~ x` answers true through Kernel#!~).
  def =~(other)
    nil
  end

  def dup
    nil
  end

  def clone(freeze: true)
    nil
  end

  def inspect
    'nil'
  end

  def nil?
    true
  end

  def singleton_class
    ::NilClass
  end

  def to_a
    []
  end

  def to_h
    `new Map()`
  end

  def to_i
    0
  end

  def to_s
    ''
  end

  def to_c
    ::Complex.new(0, 0)
  end

  def rationalize(*args)
    ::Kernel.raise ::ArgumentError if args.length > 1
    ::Kernel.Rational(0, 1)
  end

  def to_r
    ::Kernel.Rational(0, 1)
  end

  def instance_variables
    []
  end

  alias to_f to_i
end
