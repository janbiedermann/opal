# backtick_javascript: true
# use_strict: true

class ::Enumerator
  class self::ArithmeticSequence < self
    `Opal.prop(self.$$prototype, '$$is_arithmetic_seq', true)`

    `var inf = Infinity`

    %x{
      // numeric.c ruby_float_step_size: the walk count with the epsilon slack
      function $as_float_step_size(beg, fin, unit, excl) {
        var eps = Number.EPSILON, n, err, d;

        if (unit === 0) return Infinity;
        if (!isFinite(unit)) return unit > 0 ? (beg <= fin ? 1 : 0) : (beg >= fin ? 1 : 0);

        n = (fin - beg) / unit;
        err = (Math.abs(beg) + Math.abs(fin) + Math.abs(fin - beg)) / Math.abs(unit) * eps;
        if (err > 0.5) err = 0.5;

        if (excl) {
          if (n <= 0) return 0;
          if (n < 1) n = 0;
          else n = Math.floor(n - err);
          d = (n + 1) * unit + beg;
          if (beg < fin) {
            if (d < fin) n++;
          }
          else if (beg > fin) {
            if (d > fin) n++;
          }
        }
        else {
          if (n < 0) return 0;
          n = Math.floor(n + err);
          d = (n + 1) * unit + beg;
          if (beg < fin) {
            if (d <= fin) n++;
          }
          else if (beg > fin) {
            if (d >= fin) n++;
          }
        }
        return n + 1;
      }
    }

    # @private
    def initialize(range, step = undefined, creation_method = :step)
      @creation_method = creation_method
      if range.is_a? ::Array
        @step_arg1, @step_arg2, @topfx, @bypfx = *range
        @receiver_num = step
        @step = 1

        @range = if @step_arg2
                   @step = @step_arg2
                   (@receiver_num..@step_arg1)
                 elsif @step_arg1
                   (@receiver_num..@step_arg1)
                 else
                   (@receiver_num..nil)
                 end
      else
        @skipped_arg = true unless step
        @range, @step = range, step || 1
      end

      @object = self

      ::Kernel.raise ArgumentError, "step can't be 0" if @step == 0
      # Since Ruby 3.4 the step is not coerced at creation time; an
      # incompatible step only fails when the sequence is used
    end

    attr_reader :step

    def begin
      @range.begin
    end

    def end
      @range.end
    end

    def exclude_end?
      @range.exclude_end?
    end

    # @private
    def _lesser_than_end?(val)
      end_ = self.end || `inf`
      if step > 0
        exclude_end? ? val < end_ : val <= end_
      else
        exclude_end? ? val > end_ : val >= end_
      end
    end

    # @private
    def _greater_than_begin?(val)
      begin_ = self.begin || -`inf`
      if step > 0
        val > begin_
      else
        val < begin_
      end
    end

    def first(count = undefined)
      # CRuby's AS arithmetic on a beginless sequence dies in nil coercion
      if `self.$begin() === nil`
        ::Kernel.raise ::TypeError, "nil can't be coerced into Integer"
      end

      iter = self.begin || -`inf`

      return _lesser_than_end?(iter) ? iter : nil unless count

      out = []

      while _lesser_than_end?(iter) && count > 0
        out << iter
        iter += step
        count -= 1
      end

      out
    end

    def each(&block)
      return self unless block_given?

      # A Range#step-created sequence re-runs Range#step, exactly like
      # CRuby's step enumerator: the same walk, the same values. A beginless
      # one is the exception: Range#step refuses block iteration, but the
      # sequence raises from the nil arithmetic instead
      if `self.range.$$is_range && self.creation_method === 'step' && self.$begin() !== nil`
        @range.step(step, &block)
        return self
      end

      case self.begin
      when nil
        ::Kernel.raise TypeError, "nil can't be coerced into Integer"
      end

      iter = self.begin || -`inf`

      while _lesser_than_end?(iter)
        yield iter
        iter += step
      end
      self
    end

    def last(count = undefined)
      case self.end
      when `inf`, -`inf`
        ::Kernel.raise ::FloatDomainError, self.end
      when nil
        ::Kernel.raise ::RangeError, 'cannot get the last element of endless arithmetic sequence'
      end

      iter = self.end - ((self.end - self.begin) % step)
      iter -= step unless _lesser_than_end?(iter)

      return _greater_than_begin?(iter) ? iter : nil unless count

      out = []

      while _greater_than_begin?(iter) && count > 0
        out << iter
        iter -= step
        count -= 1
      end

      out.reverse
    end

    def size
      # CRuby's range_step_size over a beginless numeric range reaches
      # nil + step and raises the coercion TypeError
      if `self.$begin() === nil && self.$end() !== nil`
        ::Kernel.raise ::TypeError, "nil can't be coerced into Integer"
      end

      step_sign = step > 0 ? 1 : -1

      if !_lesser_than_end?(self.begin)
        0
      elsif [-`inf`, `inf`].include?(step)
        1
      elsif [-`inf` * step_sign, nil].include?(self.begin) ||
            [`inf` * step_sign, nil].include?(self.end)
        `inf`
      else
        %x{
          // begin/end/exclude_end? are methods here - call them, the plain
          // properties do not exist; step is the @step ivar
          var b = self.$begin(), e = self.$end(), st = self.step;
          if (b.$$is_number && e.$$is_number && st.$$is_number) {
            if (Number.isSafeInteger(b) && Number.isSafeInteger(e) && Number.isSafeInteger(st)) {
              // ruby_num_interval_step_size's FIXNUM branch
              var diff = st, delta = e - b;
              if (diff < 0) { diff = -diff; delta = -delta; }
              if (self['$exclude_end?']()) delta -= 1;
              if (delta < 0) return 0;
              return Math.floor(delta / diff) + 1;
            }
            // its Float branch: ruby_float_step_size's epsilon slack decides
            return $as_float_step_size(b, e, st, self['$exclude_end?']());
          }
        }
        iter = self.end - ((self.end - self.begin) % step)
        iter -= step unless _lesser_than_end?(iter)
        ((iter - self.begin) / step).abs.to_i + 1
      end
    end

    def ==(other)
      self.class == other.class &&
        self.begin == other.begin &&
        self.end == other.end &&
        step == other.step &&
        exclude_end? == other.exclude_end?
    end

    def hash
      [ArithmeticSequence, self.begin, self.end, step, exclude_end?].hash
    end

    def inspect
      if @receiver_num
        args = if @step_arg2
                 "(#{@topfx}#{@step_arg1.inspect}, #{@bypfx}#{@step_arg2.inspect})"
               elsif @step_arg1
                 "(#{@topfx}#{@step_arg1.inspect})"
               end

        "(#{@receiver_num.inspect}.#{@creation_method}#{args})"
      else
        args = unless @skipped_arg
                 "(#{@step})"
               end
        "((#{@range.inspect}).#{@creation_method}#{args})"
      end
    end

    alias === ==
    alias eql? ==
  end
end
