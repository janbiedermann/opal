# frozen_string_literal: false
# backtick_javascript: true
#
#--
# bigdecimal/util extends various native classes to provide the #to_d method,
# and provides BigDecimal#to_d and BigDecimal#to_digits.
#++

require 'bigdecimal'

class Number
  # call-seq:
  #     num.to_d             -> bigdecimal
  #     num.to_d(precision)  -> bigdecimal
  #
  # Returns the value as a BigDecimal. A Float's +precision+ rounds the
  # result to that many significant digits (the default keeps the
  # shortest round-trip decimal, as MRI's binary Float conversion does).
  # (Opal answers Number for Integer and Float receivers, so both
  # MRI extensions live here.)
  def to_d(*args)
    return BigDecimal(self) if args.empty?
    BigDecimal(self, `Opal.coerce_to(args[0], Opal.Integer, 'to_int')`)
  end
end

class String
  # call-seq:
  #     str.to_d  -> bigdecimal
  #
  # Returns the result of interpreting leading characters in +str+
  # as a BigDecimal; text after the number is ignored, and a string
  # that does not start with one answers zero.
  #
  #     "0.5".to_d             # => 0.5e0
  #     "123.45e1".to_d        # => 0.12345e4
  #     "45.67 degrees".to_d   # => 0.4567e2
  def to_d
    BigDecimal(`(Opal.BDH.scanPrefix(String(self)) || '0')`)
  end
end

class BigDecimal < Numeric
  # call-seq:
  #     a.to_digits -> string
  #
  # Converts a BigDecimal to a String of the form "nnnnnn.mmm".
  # This method is deprecated; use BigDecimal#to_s("F") instead.
  #
  #     d = BigDecimal("3.14")
  #     d.to_digits                  # => "3.14"
  def to_digits
    return to_s if nan? || infinite?
    to_s('F')
  end

  # call-seq:
  #     a.to_d -> bigdecimal
  #
  # Returns self.
  def to_d
    self
  end
end

class Rational < Numeric
  # call-seq:
  #     rat.to_d(precision)  -> bigdecimal
  #
  # Returns the value as a BigDecimal at +precision+ significant
  # digits.
  #
  #     Rational(22, 7).to_d(3)   # => 0.314e1
  def to_d(precision)
    BigDecimal(self, precision)
  end
end

class NilClass
  # call-seq:
  #     nil.to_d -> bigdecimal
  #
  # Returns nil represented as a BigDecimal (zero).
  #
  #     nil.to_d   # => 0.0
  def to_d
    BigDecimal(0)
  end
end
