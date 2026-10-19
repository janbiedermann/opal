# use_strict: true

class Enumerator
  class self::Product < self
    def initialize(elements)
      @elements = elements
    end

    def each(&block)
      return to_enum(:each) { size } unless block

      # the recursion walks each argument through #each_entry (the only
      # method CRuby's Product calls on them), the last argument cycling
      # fastest; a fresh walk per outer value lets rewindable sources
      # replay while a consuming enumerator ends the product
      walk = nil
      walk = lambda do |i, acc|
        if i == @elements.length
          block.call(acc)
          next
        end

        @elements[i].each_entry do |value|
          walk.call(i + 1, acc + [value])
        end
      end

      walk.call(0, [])

      self
    end

    def size
      result = 1

      @elements.each do |element|
        element_size = element.respond_to?(:size) ? element.size : nil
        return nil if element_size.nil?

        result *= element_size
      end

      result
    end

    def inspect
      "#<Enumerator::Product: #{@elements.inspect}>"
    end
  end
end
