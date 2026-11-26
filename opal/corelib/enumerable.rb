# helpers: truthy, coerce_to, eqeq, yield1, yieldX, deny_frozen_access, send, thrower, raise
# backtick_javascript: true
# use_strict: true

module ::Enumerable
  %x{
    function comparableForPattern(value) {
      if (value.length === 0) {
        return [nil];
      }

      if (value.length > 1) {
        // the yielded values become a single Array argument, so it has to be
        // a real Array (callers may pass the `arguments` of a yield)
        return [Array.isArray(value) ? value : Array.prototype.slice.call(value)];
      }

      return value;
    }

    // CRuby's Enumerable consumers take each source yield as ONE entry
    // (their C iterators have a single VALUE parameter, so proc block
    // binding packs it): zero yielded values become nil, one passes
    // through, several become an Array. Consumers that forward the
    // yields to the user block instead (map/collect, filter_map, count
    // with a block) keep the raw $yieldX shape.
    Opal.enum_entry = function (args) {
      var len = args.length;

      if (len === 0) { return nil; }
      if (len === 1) { return args[0]; }
      if (args.$$is_array) { return args.slice(0); }

      return Array.prototype.slice.call(args);
    };
  }

  def all?(pattern = undefined, &block)
    %x{
      let $return = $thrower('return');

      try {
        if (pattern !== undefined) {
          self.$each.$$p = function $$all() {
            if (!$truthy($send(pattern, '===', comparableForPattern(arguments)))) {
              $return.$throw(false, $$all.$$is_lambda);
            }
          };
        } else if (block !== nil) {
          self.$each.$$p = function $$all() {
            if (!$truthy($yieldX(block, arguments))) {
              $return.$throw(false, $$all.$$is_lambda);
            }
          };
        } else {
          self.$each.$$p = function $$all() {
            if (!$truthy(Opal.enum_entry(arguments))) {
              $return.$throw(false, $$all.$$is_lambda);
            }
          };
        }

        self.$each();
        return true;
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }
    }
  end

  def any?(pattern = undefined, &block)
    %x{
      let $return = $thrower('return');

      try {
        if (pattern !== undefined) {
          self.$each.$$p = function $$any() {
            if ($truthy($send(pattern, '===', comparableForPattern(arguments)))) {
              $return.$throw(true, $$any.$$is_lambda);
            }
          };
        } else if (block !== nil) {
          self.$each.$$p = function $$any() {
            if ($truthy($yieldX(block, arguments))) {
              $return.$throw(true, $$any.$$is_lambda);
            }
          };
        } else {
          self.$each.$$p = function $$any() {
            if ($truthy(Opal.enum_entry(arguments))) {
              $return.$throw(true, $$any.$$is_lambda);
            }
          };
        }

        self.$each();
        return false;
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }
    }
  end

  def chunk(&block)
    return to_enum(:chunk) { enumerator_size } unless block_given?

    ::Enumerator.new do |yielder|
      %x{
        let previous = nil, accumulate = [];

        function releaseAccumulate() {
          if (accumulate.length > 0) {
            // CRuby's chunk enumerator yields one value: the [key, array]
            // pair (ruby/spec's map(&:last) example binds the pair)
            #{yielder.yield(`[previous, accumulate]`)}
          }
        }

        self.$each.$$p = function() {
          let value = Opal.enum_entry(arguments);
          let key = $yield1(block, value);

          if (key === nil) {
            releaseAccumulate();
            accumulate = [];
            previous = nil;
          } else {
            if (previous === nil || previous === key) {
              accumulate.push(value);
            } else {
              releaseAccumulate();
              accumulate = [value];
            }

            previous = key;
          }
        }

        self.$each();

        releaseAccumulate();
      }
    end
  end

  def chunk_while(&block)
    ::Kernel.raise ::ArgumentError, 'no block given' unless block_given?

    # left in Ruby: a JS body needs a wrapper block to negate the test, and
    # that wrapper measured ~10% slower than this
    slice_when { |before, after| !(yield before, after) }
  end

  # Enumerator::Chain over self and the given enumerables
  def chain(*enums)
    ::Enumerator::Chain.new(self, *enums)
  end

  def collect(&block)
    return enum_for(:collect) { enumerator_size } unless block_given?

    %x{
      let result = [];

      // ruby/spec pins that the block handed to #each reports the same
      // arity as the caller's block
      let wrapper = function() {
        let value = $yieldX(block, arguments);

        result.push(value);
      };
      wrapper.$$arity = (block.$$arity != null) ? block.$$arity : block.length;

      self.$each.$$p = wrapper;

      self.$each();

      return result;
    }
  end

  def collect_concat(&block)
    return enum_for(:collect_concat) { enumerator_size } unless block_given?

    %x{
      let result = [];

      self.$each.$$p = function () {
        let value = $yield1(block, Opal.enum_entry(arguments)),
            ary = Opal.coerce_to_or_nil(value, Opal.Array, "to_ary");

        if (ary !== nil) {
          for (let i = 0, length = ary.length; i < length; i++) {
            result.push(ary[i]);
          }
        } else {
          result.push(value);
        }
      };

      self.$each();

      return result;
    }
  end

  def compact
    `self.$to_a()['$compact']()`
  end

  def count(object = undefined, &block)
    %x{
      if (object != null && block !== nil) {
        #{warn('warning: given block not used')}
      }

      let result = 0;

      if (object != null) {
        self.$each.$$p = function () {
          if ($eqeq(Opal.enum_entry(arguments), object)) {
            result++;
          }
        };
      } else if (block !== nil) {
        self.$each.$$p = function () {
          if ($truthy($yieldX(block, arguments))) {
            result++;
          }
        };
      } else {
        self.$each.$$p = function () {
          result++;
        };
      }

      self.$each();

      return result;
    }
  end

  def cycle(n = nil, &block)
    unless block_given?
      return enum_for(:cycle, n) do
        # CRuby's cycle_size: a receiver whose size answers 0 gives a
        # cycle of 0; a sized receiver with n given gives size*n (0 for
        # n <= 0); no size information answers nil (Infinity for n nil
        # when sized)
        base = respond_to?(:size) ? size : nil

        if `base === 0`
          0
        elsif n.nil?
          `base === nil || base === undefined` ? nil : ::Float::INFINITY
        elsif `base === nil || base === undefined`
          nil
        else
          n = `Opal.coerce_to_or_raise(n, Opal.Integer, "to_int")`
          n > 0 ? base * n : 0
        end
      end
    end

    unless n.nil?
      n = `Opal.coerce_to_or_raise(n, Opal.Integer, "to_int")`

      return if `n <= 0`
    end

    %x{
      let all = [], i, length, value;

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        all.push(param);
      }

      self.$each();

      if (all.length === 0) {
        return nil;
      }

      if (n === nil) {
        while (true) {
          for (i = 0, length = all.length; i < length; i++) {
            value = $yield1(block, all[i]);
          }
        }
      }
      else {
        while (n > 1) {
          for (i = 0, length = all.length; i < length; i++) {
            value = $yield1(block, all[i]);
          }

          n--;
        }
      }
    }
  end

  def detect(ifnone = undefined, &block)
    return enum_for :detect, ifnone unless block_given?

    %x{
      let $return = $thrower('return');

      try {
        self.$each.$$p = function $$detect() {
          let value = Opal.enum_entry(arguments);

          if ($truthy($yield1(block, value))) {
            $return.$throw(value, $$detect.$$is_lambda);
          }
        };

        self.$each();
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }

      if (ifnone !== undefined) {
        // CRuby answers nil for the nil ifnone and sends #call to
        // anything else (NoMethodError when it has none)
        if (ifnone !== nil) {
          return $send(ifnone, 'call');
        }
        return nil;
      }

      return nil;
    }
  end

  def drop(number)
    number = `$coerce_to(number, Opal.Integer, 'to_int')`

    if `number < 0`
      ::Kernel.raise ::ArgumentError, 'attempt to drop negative size'
    end

    %x{
      let result  = [],
          current = 0;

      self.$each.$$p = function() {
        if (number <= current) {
          result.push(Opal.enum_entry(arguments));
        }

        current++;
      };

      self.$each()

      return result;
    }
  end

  def drop_while(&block)
    return enum_for :drop_while unless block_given?

    %x{
      let result   = [],
          dropping = true;

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments);

        if (dropping) {
          let value = $yield1(block, param);

          if (!$truthy(value)) {
            dropping = false;
            result.push(param);
          }
        }
        else {
          result.push(param);
        }
      };

      self.$each();

      return result;
    }
  end

  def each_cons(n, &block)
    if `arguments.length != 1`
      ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} for 1)"
    end

    n = ::Opal.try_convert n, ::Integer, :to_int

    if `n <= 0`
      ::Kernel.raise ::ArgumentError, 'invalid size'
    end

    unless block_given?
      return enum_for(:each_cons, n) do
        enum_size = enumerator_size
        if enum_size.nil?
          nil
        elsif enum_size == 0 || enum_size < n
          0
        else
          enum_size - n + 1
        end
      end
    end

    %x{
      let buffer = [];

      self.$each.$$p = function() {
        let element = Opal.enum_entry(arguments);
        buffer.push(element);
        if (buffer.length > n) {
          buffer.shift();
        }
        if (buffer.length == n) {
          $yield1(block, buffer.slice(0, n));
        }
      }

      self.$each();

      return self;
    }
  end

  def each_entry(*data, &block)
    unless block_given?
      return to_enum(:each_entry, *data) { enumerator_size }
    end

    %x{
      self.$each.$$p = function() {
        let item = Opal.enum_entry(arguments);

        $yield1(block, item);
      }

      self.$each(...data);

      return self;
    }
  end

  def each_slice(n, &block)
    n = `$coerce_to(#{n}, Opal.Integer, 'to_int')`

    if `n <= 0`
      ::Kernel.raise ::ArgumentError, 'invalid slice size'
    end

    return enum_for(:each_slice, n) { respond_to?(:size) ? (size / n).ceil : nil } unless block_given?

    %x{
      let slice = []

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments);

        slice.push(param);

        if (slice.length === n) {
          $yield1(block, slice);
          slice = [];
        }
      };

      self.$each();

      // our "last" group, if smaller than n then won't have been yielded
      if (slice.length > 0) {
        $yield1(block, slice);
      }
    }

    self
  end

  def each_with_index(*args, &block)
    return enum_for(:each_with_index, *args) { enumerator_size } unless block_given?

    # CRuby 3.4+: each_with_index answers the underlying each call's
    # return value, and the walk re-enters each (for an Enumerator
    # receiver that re-dispatches the source method with the block, as
    # CRuby does) - so select.each_with_index { true } runs select over
    # the pairs and answers the selected Array. The block's value passes
    # through the wrapper: the re-dispatched source method sees it.
    %x{
      let index = 0;

      function ewi_wrapper() {
        let param = Opal.enum_entry(arguments);

        index++;

        return block(param, index - 1);
      }

      self.$each.$$p = ewi_wrapper;

      self.$each(...args);

      return self;
    }
  end

  def each_with_object(object, &block)
    return enum_for(:each_with_object, object) { enumerator_size } unless block_given?

    %x{
      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments);

        block(param, object);
      };

      self.$each();
    }

    object
  end

  def entries(*args)
    %x{
      let result = [];

      self.$each.$$p = function() {
        result.push(Opal.enum_entry(arguments));
      };

      self.$each(...args);

      return result;
    }
  end

  def filter_map(&block)
    return enum_for(:filter_map) { enumerator_size } unless block_given?

    %x{
      let result = [];

      self.$each.$$p = function () {
        // CRuby's filter_map forwards the yielded values to the block raw
        let value = $yieldX(block, arguments);

        if ($truthy(value)) {
          result.push(value);
        }
      };

      self.$each();

      return result;
    }
  end

  def find_all(&block)
    return enum_for(:find_all) { enumerator_size } unless block_given?

    %x{
      let result = [];

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        if ($truthy(value)) {
          result.push(param);
        }
      };

      self.$each();

      return result;
    }
  end

  def find_index(object = undefined, &block)
    return enum_for :find_index if `object === undefined && block === nil`

    %x{
      if (object != null && block !== nil) {
        #{warn('warning: given block not used')}
      }
    }

    index = 0

    if `object != null`
      each do |*value|
        if ::Opal.destructure(value) == object
          return index
        end

        `index += 1`
      end
    else
      each do |*value|
        if yield(*value)
          return index
        end

        `index += 1`
      end
    end

    nil
  end

  def first(number = undefined)
    if `number === undefined`
      %x{
        // a Generator-backed (or Lazy) source packs its yielded values
        // for Enumerable#first, as everywhere in Enumerable
        let $return = $thrower('return');

        try {
          self.$each.$$p = function () {
            $return.$throw(Opal.enum_entry(arguments), false);
          };

          self.$each();
        } catch ($e) {
          if ($e === $return) return $e.$v;
          throw $e;
        } finally {
          $return.is_orphan = true;
        }

        return nil;
      }
    else
      result = []
      number = `$coerce_to(number, Opal.Integer, 'to_int')`

      if `number < 0`
        ::Kernel.raise ::ArgumentError, 'attempt to take negative size'
      end

      if `number == 0`
        return []
      end

      current = 0

      each do |*args|
        `result.push(Opal.enum_entry(args))`

        if `number <= ++current`
          return result
        end
      end

      result
    end
  end

  def grep(pattern, &block)
    %x{
      let result = [];

      self.$each.$$p = function $$grep() {
        let matched;

        // CRuby's grep matching rule: a Regexp pattern is matched directly
        // and only the block walk records $~ (match or nil, the
        // sets-$~ family); the no-block walk leaves $~ alone - which is
        // why it must not route a Regexp through ===, whose match records.
        // Non-Regexp patterns go through === as ordinary objects.
        if (pattern.$$is_regexp) {
          let str = Opal.coerce_to_or_nil(Opal.enum_entry(arguments), Opal.String, "to_str");

          if (str === nil || str === undefined) {
            matched = false;

            // a block walk records a non-string element's failed match as
            // nil too (the === semantics the block path follows)
            if (block !== nil) { #{$~ = nil}; }
          } else {
            let m = pattern.exec(str);

            if (block !== nil) {
              if (m) {
                #{$~ = ::MatchData.new(`pattern`, `m`)};
              } else {
                #{$~ = nil};
              }
            }

            matched = m !== null;
          }
        } else {
          matched = $truthy($send(pattern, '===', comparableForPattern(arguments)));
        }

        if (!matched) {
          return;
        }

        // the yielded values, as an Array the caller can see
        let value = arguments.length > 1 ? Array.prototype.slice.call(arguments) : arguments;

        if (block !== nil) {
          result.push($yieldX(block, arguments.length > 1 ? [value] : value));
        } else {
          result.push(arguments.length <= 1 ? value[0] ?? nil : value);
        }
      };

      self.$each();

      return result;
    }
  end

  def grep_v(pattern, &block)
    %x{
      let result = [];

      self.$each.$$p = function $$grep_v() {
        let matched;

        // grep's $~ rule, as in #grep above: a Regexp is matched directly,
        // recording only when a block is given
        if (pattern.$$is_regexp) {
          let str = Opal.coerce_to_or_nil(Opal.enum_entry(arguments), Opal.String, "to_str");

          if (str === nil || str === undefined) {
            matched = false;

            // a block walk records a non-string element's failed match as
            // nil too (the === semantics the block path follows)
            if (block !== nil) { #{$~ = nil}; }
          } else {
            let m = pattern.exec(str);

            if (block !== nil) {
              if (m) {
                #{$~ = ::MatchData.new(`pattern`, `m`)};
              } else {
                #{$~ = nil};
              }
            }

            matched = m !== null;
          }
        } else {
          matched = $truthy($send(pattern, '===', comparableForPattern(arguments)));
        }

        if (matched) {
          return;
        }

        // the yielded values, as an Array the caller can see
        let value = arguments.length > 1 ? Array.prototype.slice.call(arguments) : arguments;

        if (block !== nil) {
          result.push($yieldX(block, arguments.length > 1 ? [value] : value));
        } else {
          result.push(arguments.length <= 1 ? value[0] ?? nil : value);
        }
      };

      self.$each();

      return result;
    }
  end

  def group_by(&block)
    return enum_for(:group_by) { enumerator_size } unless block_given?

    %x{
      let hash = Opal.hash_new();

      self.$each.$$p = function () {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param),
            ary = Opal.hash_get(hash, value);

        if (ary === undefined) {
          ary = [];
          Opal.hash_put(hash, value, ary);
        }

        ary.push(param);
      };

      self.$each();

      return hash;
    }
  end

  def include?(obj)
    %x{
      let $return = $thrower('return');

      try {
        self.$each.$$p = function $$include() {
          if ($eqeq(Opal.enum_entry(arguments), obj)) {
            $return.$throw(true, $$include.$$is_lambda);
          }
        };

        self.$each();
        return false;
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }
    }
  end

  def inject(object = undefined, sym = undefined, &block)
    %x{
      let result = object;

      // CRuby's C signature is (init_or_sym, sym): no arguments at all is
      // an arity error raised before any walking
      if (block === nil && object === undefined) {
        $raise(Opal.ArgumentError, 'wrong number of arguments (given 0, expected 1..2)');
      }

      if (block !== nil && sym === undefined) {
        self.$each.$$p = function() {
          let value = Opal.enum_entry(arguments);

          if (result === undefined) {
            result = value;
            return;
          }

          value = $yieldX(block, [result, value]);

          result = value;
        };
      }
      else {
        if (sym === undefined) {
          sym    = object;
          result = undefined;
        }

        // Opal has Symbol == String, so the symbol argument is checked
        // as a String and anything else goes through to_str (CRuby's
        // "is not a symbol nor a string" TypeError otherwise)
        if (!(typeof sym === 'string' || (sym && sym.$$is_string))) {
          let coerced = #{::Opal.try_convert sym, ::String, :to_str};

          if (coerced === nil) {
            #{::Kernel.raise ::TypeError, "#{sym.inspect} is not a symbol nor a string"};
          }

          sym = coerced;
        }

        self.$each.$$p = function() {
          let value = Opal.enum_entry(arguments);

          if (result === undefined) {
            result = value;
            return;
          }

          result = #{`result`.__send__ sym, `value`};
        };
      }

      self.$each();

      return result ?? nil;
    }
  end

  # CRuby's Enumerable#join: collect the elements and let Array#join stringify
  # them (a nil separator is $,, which Array#join resolves itself)
  def join(sep = nil)
    to_a.join(sep)
  end

  def lazy
    ::Enumerator::Lazy.new(self, enumerator_size) do |enum, *args|
      enum.yield(*args)
    end
  end

  def enumerator_size
    `self['$respond_to?']('size') ? self.$size() : nil`
  end

  def max(n = undefined, &block)
    %x{
      if (n === undefined || n === nil) {
        let result, value;

        self.$each.$$p = function() {
          let item = Opal.enum_entry(arguments);

          if (result === undefined) {
            result = item;
            return;
          }

          if (block !== nil) {
            value = $yieldX(block, [item, result]);
          } else {
            value = #{`item` <=> `result`};
          }

          if (value === nil) {
            #{::Kernel.raise ::ArgumentError, 'comparison failed'};
          }

          // CRuby's sort_cmp_i: a numeric block answer is read directly,
          // any other object is asked with #>(0) then #<(0)
          if (value.$$is_number) {
            if (value > 0) {
              result = item;
            }
          }
          else if ($truthy(value['$>'](0))) {
            result = item;
          }
          else {
            $truthy(value['$<'](0));
          }
        }

        self.$each();

        return result ?? nil;
      }

      n = $coerce_to(n, Opal.Integer, 'to_int');

      if (Number.isFinite(n) && n >= 0 && n <= 64) {
        if (n === 0) {
          return [];
        }

        let best = [];

        function compareMax(a, b) {
          let cmp = (block !== nil) ? $yieldX(block, [a, b]) : #{`a` <=> `b`};

          if (cmp === nil) {
            #{::Kernel.raise ::ArgumentError, 'comparison failed'};
          }

          return cmp;
        }

        self.$each.$$p = function () {
          let item = Opal.enum_entry(arguments);

          if (best.length < n) {
            best.push(item);

            let i = best.length - 1;
            while (i > 0 && compareMax(item, best[i - 1]) > 0) {
              best[i] = best[i - 1];
              i--;
            }
            best[i] = item;
          } else if (compareMax(item, best[n - 1]) > 0) {
            best.push(item);

            let i = n;
            while (i > 0 && compareMax(item, best[i - 1]) > 0) {
              best[i] = best[i - 1];
              i--;
            }
            best[i] = item;
            best.pop();
          }
        };

        self.$each();

        return best;
      }
    }

    sort(&block).reverse.first(n)
  end

  def max_by(n = nil, &block)
    return enum_for(:max_by, n) { enumerator_size } unless block

    unless n.nil?
      return sort_by(&block).reverse.take n
    end

    %x{
      let result,
          by;

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        if (result === undefined) {
          result = param;
          by     = value;
          return;
        }

        if (#{`value` <=> `by`} > 0) {
          result = param
          by     = value;
        }
      };

      self.$each();

      return result ?? nil;
    }
  end

  def min(n = nil, &block)
    %x{
      if (n === undefined || n === nil) {
        let result;

        if (block !== nil) {
          self.$each.$$p = function() {
            let param = Opal.enum_entry(arguments);

            if (result === undefined) {
              result = param;
              return;
            }

            let value = block(param, result);

            if (value === nil) {
              #{::Kernel.raise ::ArgumentError, 'comparison failed'};
            }

            // CRuby's sort_cmp_i: a numeric block answer is read directly,
            // any other object is asked with #>(0) then #<(0)
            let is_num = value.$$is_number,
                gt = is_num ? value > 0 : $truthy(value['$>'](0));

            if (!gt && (is_num ? value < 0 : $truthy(value['$<'](0)))) {
              result = param;
            }
          };
        }
        else {
          self.$each.$$p = function() {
            let param = Opal.enum_entry(arguments);

            if (result === undefined) {
              result = param;
              return;
            }

            if (#{::Opal.compare(`param`, `result`)} < 0) {
              result = param;
            }
          };
        }

        self.$each();

        return result ?? nil;
      }

      n = $coerce_to(n, Opal.Integer, 'to_int');

      if (Number.isFinite(n) && n >= 0 && n <= 64) {
        if (n === 0) {
          return [];
        }

        let best = [];

        function compareMin(a, b) {
          let cmp = (block !== nil) ? $yieldX(block, [a, b]) : #{::Opal.compare(`a`, `b`)};

          if (cmp === nil) {
            #{::Kernel.raise ::ArgumentError, 'comparison failed'};
          }

          return cmp;
        }

        self.$each.$$p = function () {
          let item = Opal.enum_entry(arguments);

          if (best.length < n) {
            best.push(item);

            let i = best.length - 1;
            while (i > 0 && compareMin(item, best[i - 1]) < 0) {
              best[i] = best[i - 1];
              i--;
            }
            best[i] = item;
          } else if (compareMin(item, best[n - 1]) < 0) {
            best.push(item);

            let i = n;
            while (i > 0 && compareMin(item, best[i - 1]) < 0) {
              best[i] = best[i - 1];
              i--;
            }
            best[i] = item;
            best.pop();
          }
        };

        self.$each();

        return best;
      }
    }

    if block_given?
      return sort { |a, b| yield a, b }.take n
    else
      return sort.take n
    end
  end

  def min_by(n = nil, &block)
    return enum_for(:min_by, n) { enumerator_size } unless block

    unless n.nil?
      return sort_by(&block).take n
    end

    %x{
      let result,
          by;

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        if (result === undefined) {
          result = param;
          by     = value;
          return;
        }

        if (#{`value` <=> `by`} < 0) {
          result = param
          by     = value;
        }
      };

      self.$each();

      return result ?? nil;
    }
  end

  def minmax(&block)
    %x{
      let min = nil, max = nil, first_time = true;

      self.$each.$$p = function () {
        let element = Opal.enum_entry(arguments);

        if (first_time) {
          min = max = element;
          first_time = false;
        } else {
          let min_cmp = (block !== nil) ? $yieldX(block, [min, element]) : #{`min` <=> `element`};

          if (min_cmp === nil) {
            #{::Kernel.raise ::ArgumentError, 'comparison failed'}
          } else if (min_cmp > 0) {
            min = element;
          }

          let max_cmp = (block !== nil) ? $yieldX(block, [max, element]) : #{`max` <=> `element`};

          if (max_cmp === nil) {
            #{::Kernel.raise ::ArgumentError, 'comparison failed'}
          } else if (max_cmp < 0) {
            max = element;
          }
        }
      };

      self.$each();

      return [min, max];
    }
  end

  def minmax_by(&block)
    return enum_for(:minmax_by) { enumerator_size } unless block

    %x{
      let min_result = nil,
          max_result = nil,
          min_by,
          max_by;

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        if ((min_by === undefined) || #{`value` <=> `min_by`} < 0) {
          min_result = param;
          min_by     = value;
        }

        if ((max_by === undefined) || #{`value` <=> `max_by`} > 0) {
          max_result = param;
          max_by     = value;
        }
      };

      self.$each();

      return [min_result, max_result];
    }
  end

  def none?(pattern = undefined, &block)
    %x{
      let $return = $thrower('return');

      try {
        if (pattern !== undefined) {
          self.$each.$$p = function $$none() {
            if ($truthy($send(pattern, '===', comparableForPattern(arguments)))) {
              $return.$throw(false, $$none.$$is_lambda);
            }
          };
        } else if (block !== nil) {
          self.$each.$$p = function $$none() {
            if ($truthy($yieldX(block, arguments))) {
              $return.$throw(false, $$none.$$is_lambda);
            }
          };
        } else {
          self.$each.$$p = function $$none() {
            if ($truthy(Opal.enum_entry(arguments))) {
              $return.$throw(false, $$none.$$is_lambda);
            }
          };
        }

        self.$each();
        return true;
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }
    }
  end

  def one?(pattern = undefined, &block)
    %x{
      let count = 0,
          $return = $thrower('return');

      try {
        if (pattern !== undefined) {
          self.$each.$$p = function $$one() {
            if ($truthy($send(pattern, '===', comparableForPattern(arguments))) && ++count > 1) {
              $return.$throw(false, $$one.$$is_lambda);
            }
          };
        } else if (block !== nil) {
          self.$each.$$p = function $$one() {
            if ($truthy($yieldX(block, arguments)) && ++count > 1) {
              $return.$throw(false, $$one.$$is_lambda);
            }
          };
        } else {
          self.$each.$$p = function $$one() {
            if ($truthy(Opal.enum_entry(arguments)) && ++count > 1) {
              $return.$throw(false, $$one.$$is_lambda);
            }
          };
        }

        self.$each();
        return count === 1;
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }
    }
  end

  def partition(&block)
    return enum_for(:partition) { enumerator_size } unless block_given?

    %x{
      let truthy = [], falsy = [], result;

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        if ($truthy(value)) {
          truthy.push(param);
        }
        else {
          falsy.push(param);
        }
      };

      self.$each();

      return [truthy, falsy];
    }
  end

  def reject(&block)
    return enum_for(:reject) { enumerator_size } unless block_given?

    %x{
      let result = [];

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments),
            value = $yield1(block, param);

        if (!$truthy(value)) {
          result.push(param);
        }
      };

      self.$each();

      return result;
    }
  end

  def reverse_each(&block)
    return enum_for(:reverse_each) { enumerator_size } unless block_given?

    %x{
      // CRuby packs each source yield (rb_enum_values_pack) both into the
      // returned array and into the block calls
      let result = [];

      self.$each.$$p = function() {
        result.push(Opal.enum_entry(arguments));
      };

      self.$each();

      for (let i = result.length - 1; i >= 0; i--) {
        $yield1(block, result[i]);
      }

      return result;
    }
  end

  def slice_before(pattern = undefined, &block)
    if `pattern === undefined && block === nil`
      ::Kernel.raise ::ArgumentError, 'both pattern and block are given'
    end

    if `pattern !== undefined && block !== nil || arguments.length > 1`
      ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} expected 1)"
    end

    ::Enumerator.new do |e|
      %x{
        let slice = [];

        if (block !== nil) {
          if (pattern === undefined) {
            self.$each.$$p = function() {
              let param = Opal.enum_entry(arguments),
                  value = $yield1(block, param);

              if ($truthy(value) && slice.length > 0) {
                #{e << `slice`};
                slice = [];
              }

              slice.push(param);
            };
          }
          else {
            self.$each.$$p = function() {
              let param = Opal.enum_entry(arguments),
                  value = block(param, #{pattern.dup});

              if ($truthy(value) && slice.length > 0) {
                #{e << `slice`};
                slice = [];
              }

              slice.push(param);
            };
          }
        }
        else {
          self.$each.$$p = function() {
            let param = Opal.enum_entry(arguments),
                value = #{pattern === `param`};

            if ($truthy(value) && slice.length > 0) {
              #{e << `slice`};
              slice = [];
            }

            slice.push(param);
          };
        }

        self.$each();

        if (slice.length > 0) {
          #{e << `slice`};
        }
      }
    end
  end

  def slice_after(pattern = undefined, &block)
    if `pattern === undefined && block === nil`
      ::Kernel.raise ::ArgumentError, 'both pattern and block are given'
    end

    if `pattern !== undefined && block !== nil || arguments.length > 1`
      ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} expected 1)"
    end

    if `pattern !== undefined`
      block = ::Kernel.proc { |e| pattern === e }
    end

    ::Enumerator.new do |yielder|
      %x{
        let accumulate;

        self.$each.$$p = function() {
          let element = Opal.enum_entry(arguments),
              end_chunk = $yield1(block, element);

          if (accumulate == null) {
            accumulate = [];
          }

          if ($truthy(end_chunk)) {
            accumulate.push(element);
            #{yielder.yield(`accumulate`)};
            accumulate = null;
          } else {
            accumulate.push(element)
          }
        }

        self.$each();

        if (accumulate != null) {
          #{yielder.yield(`accumulate`)};
        }
      }
    end
  end

  def slice_when(&block)
    ::Kernel.raise ::ArgumentError, 'wrong number of arguments (0 for 1)' unless block_given?

    ::Enumerator.new do |yielder|
      %x{
        // CRuby keeps a pending buffer over packed entries: block(prev,
        // entry) answers a boundary between the two, and the walk's last
        // element is appended when the source ends (a single-element
        // source answers [[element]] without ever calling the block)
        let buffer = [], have_prev = false, prev = nil;

        self.$each.$$p = function () {
          let entry = Opal.enum_entry(arguments);

          if (have_prev) {
            buffer.push(prev);

            if ($truthy($yieldX(block, [prev, entry]))) {
              #{yielder.yield(`buffer`)};
              buffer = [];
            }
          }

          prev = entry;
          have_prev = true;
        };

        self.$each();

        if (have_prev) {
          buffer.push(prev);
          #{yielder.yield(`buffer`)};
        }
      }
    end
  end

  def sort(&block)
    %x{
      let ary = self.$to_a();

      if (block !== nil) {
        ary.$sort.$$p = block;
      }

      return ary.$sort();
    }
  end

  def sort_by(&block)
    return enum_for(:sort_by) { enumerator_size } unless block_given?

    %x{
      let pairs = [];

      // the block handed to #each answers arity -1 (ruby/spec's mock gate
      // verifies it can be yielded anything)
      let collect_pair = function $$sort_by() {
        let arg = Opal.enum_entry(arguments);
        pairs.push([$yield1(block, arg), arg]);
      };
      collect_pair.$$arity = -1;

      self.$each.$$p = collect_pair;

      self.$each();

      // the same comparison Array#sort! does, without its two array copies
      pairs.sort(function $$sort_by_cmp(a, b) {
        let ret = a[0]['$<=>'](b[0]);

        if (ret === nil) {
          #{::Kernel.raise ::ArgumentError, "comparison of #{`a[0]`.inspect} with #{`b[0]`.inspect} failed"}
        }

        return ret > 0 ? 1 : (ret < 0 ? -1 : 0);
      });

      for (let i = 0, length = pairs.length; i < length; i++) {
        pairs[i] = pairs[i][1];
      }

      return pairs;
    }
  end

  # This method implements the Kahan summation algorithm if it is possible to apply one.
  def sum(initial = 0, &block)
    %x{
      let result = initial,
          compensation = 0;

      self.$each.$$p = function () {
        let item = (block !== nil) ? $yieldX(block, arguments) : Opal.enum_entry(arguments);

        if (typeof item === "number") {
          if (Number.isFinite(item) && typeof result === "number" && typeof compensation === "number") {
            let y = item - compensation,
                t = result + y;
            compensation = (t - result) - y;
            result = t;
          } else {
            result = #{`result` + `item`};
          }
        } else if (#{`item`.respond_to?(:-)} && !#{[::Float::INFINITY, -::Float::INFINITY].include?(`item`)}) {
          let y = #{`item` - `compensation`},
              t = #{`result` + `y`};
          compensation = #{(`t` - `result`) - `y`};
          result = t;
        } else {
          result = #{`result` + `item`};
        }
      };

      self.$each();

      return result;
    }
  end

  def take(num)
    `self.$first(num)`
  end

  def take_while(&block)
    return enum_for :take_while unless block

    %x{
      // CRuby stops the walk at the first falsy value and answers the
      // collected entries (one per yield, packed). The block itself gets
      // the raw yield (ruby/spec's "initial args" example), the result
      // array carries the packed entries.
      let result = [],
          $return = $thrower('return');

      try {
        self.$each.$$p = function () {
          if (!$truthy($yieldX(block, arguments))) {
            $return.$throw(result, false);
          }

          result.push(Opal.enum_entry(arguments));
        };

        self.$each();
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }

      return result;
    }
  end

  def uniq(&block)
    %x{
      let hash = Opal.hash_new(),
          result = [];

      self.$each.$$p = function () {
        let value = Opal.enum_entry(arguments),
            produced = (block !== nil) ? $yield1(block, value) : value;

        if (Opal.hash_get(hash, produced) === undefined) {
          Opal.hash_put(hash, produced, value);
          result.push(value);
        }
      };

      self.$each();

      return result;
    }
  end

  def tally(hash = undefined)
    if `hash !== undefined`
      hash = ::Opal.coerce_to!(hash, ::Hash, :to_hash)
      `$deny_frozen_access(hash)`
    end

    %x{
      let out = (hash !== undefined) ? hash : Opal.hash_new();

      self.$each.$$p = function () {
        let item = Opal.enum_entry(arguments),
            count = Opal.hash_get(out, item);

        if (count === undefined) {
          count = 0;
        }

        Opal.hash_put(out, item, #{`count` + 1});
      };

      self.$each();

      return out;
    }
  end

  def to_h(*args, &block)
    return map(&block).to_h(*args) if block_given?

    %x{
      let hash = #{{}};

      self.$each.$$p = function() {
        let param = Opal.enum_entry(arguments);
        let ary = Opal.coerce_to_or_nil(param, Opal.Array, "to_ary"), key, val;
        if (!ary.$$is_array) {
          #{::Kernel.raise ::TypeError, "wrong element type #{`param`.class} (expected array)"}
        }
        if (ary.length !== 2) {
          #{::Kernel.raise ::ArgumentError, "element has wrong array length (expected 2, was #{`ary`.length})"}
        }
        key = ary[0];
        val = ary[1];

        Opal.hash_put(hash, key, val);
      };

      self.$each(...args);

      return hash;
    }
  end

  def to_set(klass = ::Set, *args, &block)
    # Ruby >= 4.0 refuses to build a Set from an endless range
    if `self.$$is_range && self.end === nil`
      ::Kernel.raise ::RangeError, 'cannot convert endless range to a set'
    end

    # Ruby >= 4.0 deprecates passing arguments to to_set; a default argument
    # cannot tell an omitted klass from an explicit one, so scan the arity
    warn 'passing arguments to Enumerable#to_set is deprecated, without arguments is recommended', uplevel: 1 unless args.empty? && block.nil? && klass == ::Set

    `$send(klass, 'new', [self, ...args], block)`
  end

  def zip(*others, &block)
    %x{
      // Array#zip does the walking; the block (which makes zip answer nil
      // and hands it each row) is forwarded
      let ary = self.$to_a();

      if (block !== nil) {
        ary.$zip.$$p = block;
      }

      return ary.$zip.apply(ary, others);
    }
  end

  alias find detect
  alias filter find_all
  alias flat_map collect_concat
  alias map collect
  alias member? include?
  alias reduce inject
  alias select find_all
  alias to_a entries
end
