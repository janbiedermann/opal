class ::Array
  def deconstruct
    self
  end
end

class ::Hash
  def deconstruct_keys(_)
    self
  end
end

class ::Struct
  alias deconstruct to_a
  # Struct#deconstruct_keys itself lives in corelib/struct.rb with the
  # CRuby walk (pattern_matching/base.rb used to carry an approximation
  # here, which loaded after corelib/struct.rb and overwrote it)
end

class ::NoMatchingPatternError < ::StandardError; end

class ::NoMatchingPatternKeyError < ::NoMatchingPatternError
  def initialize(message = nil, matchee: nil, key: nil)
    @matchee = matchee
    @key = key
    super(message)
  end

  attr_reader :matchee, :key
end
