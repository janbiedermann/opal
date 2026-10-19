# helpers: truthy, falsy, yield1, hash_get, hash_put, hash_delete, coerce_to, coerce_to_or_nil, coerce_to_or_raise, respond_to, deny_frozen_access, freeze, opal32_init, opal32_add, hash_ids, cyclic_hash, has_own, eqeq, find_super, send2, raise, gvars
# backtick_javascript: true

require 'corelib/enumerable'
require 'corelib/numeric'

class ::Array < `Array`
  include ::Enumerable

  # Mark all javascript arrays as being valid ruby arrays
  `Opal.prop(self.$$prototype, '$$is_array', true)`

  %x{
    // Recent versions of V8 (> 7.1) only use an optimized implementation when Array.prototype is unmodified.
    // For instance, "array-splice.tq" has a "fast path" (ExtractFastJSArray, defined in "src/codegen/code-stub-assembler.cc")
    // but it's only enabled when "IsPrototypeInitialArrayPrototype()" is true.
    //
    // Older versions of V8 were using relatively fast JS-with-extensions code even when Array.prototype is modified:
    // https://github.com/v8/v8/blob/7.0.1/src/js/array.js#L599-L642
    //
    // In short, Array operations are slow in recent versions of V8 when the Array.prototype has been tampered.
    // So, when possible, we are using faster open-coded version to boost the performance.

    // As of V8 8.4, depending on the size of the array, this is up to ~25x times faster than Array#shift()
    // Implementation is heavily inspired by: https://github.com/nodejs/node/blob/ba684805b6c0eded76e5cd89ee00328ac7a59365/lib/internal/util.js#L341-L347
    function shiftNoArg(list) {
      const r = list[0];
      let index = 1;
      const length = list.length;
      for (; index < length; index++) {
        list[index - 1] = list[index];
      }
      list.pop();
      return r;
    }

    // Reverses list[i..j] in place (used by Array#rotate!).
    function reverseRange(list, i, j) {
      while (i < j) {
        const t = list[i];
        list[i++] = list[j];
        list[j--] = t;
      }
    }

    function toArraySubclass(obj, klass) {
      if (klass.$$name === Opal.Array) {
        return obj;
      } else {
        return klass.$allocate().$replace(#{`obj`.to_a});
      }
    }

    // A helper for keep_if and delete_if, filter is either Opal.truthy
    // or Opal.falsy.
    function filterIf(self, filter, block) {
      let value, raised = null, i2 = 0;

      // self.length is re-read each step: the block may append to self and
      // those elements must be visited (ruby/spec iterable_and_tolerating_size_increasing).
      for (let i = 0; i < self.length; i++) {
        if (raised === null) {
          try {
            value = $yield1(block, self[i])
          } catch(error) {
            raised = error;
          }
        }

        if (raised !== null || filter(value)) {
          self[i2++] = self[i];
        }
      }

      if (i2 !== self.length) self.length = i2;

      if (raised !== null) throw raised;
    }

    function convertToArray(array) {
      if (!array.$$is_array) {
        array = $coerce_to(array, #{::Array}, 'to_ary');
      }
      return #{`array`.to_a};
    }

    // Linear scan for the small-array set operations (see &, | and -):
    // identity first, then #eql? - the same order as the hash model's
    // bucket check, and what keeps #hash out of these paths entirely.
    function ary_eql_scan(array, item) {
      for (let j = 0, jlen = array.length; j < jlen; j++) {
        if (item === array[j] || item['$eql?'](array[j]))
          return true;
      }
      return false;
    }

    function fast_push(arr, objects) {
      // push(...objects) for arrays longer than 32767 may cause various argument errors in browsers
      // but may be faster than a for loop, which pushes each element separately
      const length = objects.length;
      if (length < 32767) {
        arr.push(...objects);
      } else {
        for (let i = 0; i < length; i++) {
          arr.push(objects[i]);
        }
      }
    }

    // Shared deep comparison for Array#== and Array#eql?. The `eql` flag
    // selects the leaf comparison (eql? vs ==) and the matching coercion and
    // identity-shortcut rules of each operator.
    function arrayEqual(array, other, recursed, eql) {
      let i, length, a, b;

      if (!eql && array === other) {
        return true;
      }

      if (!other.$$is_array) {
        if (!eql && $respond_to(other, '$to_ary')) {
          return $eqeq(other, array);
        }
        return false;
      }

      if (!eql && array.$$constructor !== Array) {
        array = array.$to_a();
      }
      if (eql || other.$$constructor !== Array) {
        other = other.$to_a();
      }

      if (array.length !== other.length) {
        return false;
      }

      recursed[array.$object_id()] = true;

      for (i = 0, length = array.length; i < length; i++) {
        a = array[i];
        b = other[i];
        if (a.$$is_array) {
          if (b.$$is_array && b.length !== a.length) {
            return false;
          }
          if (!$has_own(recursed, a.$object_id())) {
            if (!arrayEqual(a, b, recursed, eql)) {
              return false;
            }
          }
        } else {
          if (eql ? !$truthy(a['$eql?'](b)) : !$eqeq(a, b)) {
            return false;
          }
        }
      }

      return true;
    }
  }

  def self.[](*objects)
    `toArraySubclass(objects, self)`
  end

  def initialize(size = nil, obj = nil, &block)
    %x{
      $deny_frozen_access(self);

      if (obj !== nil && block !== nil) {
        #{::Kernel.warn('warning: block supersedes default value argument')}
      }

      if (size > #{::Integer::MAX}) {
        #{::Kernel.raise ::ArgumentError, 'array size too big'}
      }

      if (arguments.length > 2) {
        #{::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} for 0..2)"}
      }

      if (arguments.length === 0) {
        if (self.length > 0) self.splice(0, self.length);
        return self;
      }

      if (arguments.length === 1) {
        if (size.$$is_array) {
          #{replace(size.to_a)}
          return self;
        } else if (#{size.respond_to?(:to_ary, true)}) {
          #{replace(size.to_ary)}
          return self;
        }
      }

      size = $coerce_to(size, Opal.Integer, 'to_int');

      if (size < 0) {
        #{::Kernel.raise ::ArgumentError, 'negative array size'}
      }

      self.splice(0, self.length);
      let i, value;

      if (block === nil) {
        for (i = 0; i < size; i++) {
          self.push(obj);
        }
      }
      else {
        for (i = 0, value; i < size; i++) {
          value = block(i);
          self[i] = value;
        }
      }

      return self;
    }
  end

  def self.try_convert(obj)
    `$coerce_to_or_nil(#{obj}, Opal.Array, "to_ary")`
  end

  def &(other)
    %x{
      other = convertToArray(other)

      if (self.length === 0 || other.length === 0) {
        return [];
      }

      // CRuby hashes only when both arrays are over the small-array
      // limit (16); up to that the answer comes from linear #eql? scans
      // and #hash is never called. Each element of other matches at
      // most one element of self (the hash path's hash-delete
      // semantics) and the result keeps only first occurrences.
      if (self.length <= 16 && other.length <= 16) {
        let lin = [], taken = new Uint8Array(other.length), li, lj, litem;

        for (li = 0, litem; li < self.length; li++) {
          litem = self[li];

          if (ary_eql_scan(lin, litem))
            continue;

          for (lj = 0; lj < other.length; lj++) {
            if (!taken[lj] && (litem === other[lj] || litem['$eql?'](other[lj]))) {
              taken[lj] = 1;
              lin.push(litem);
              break;
            }
          }
        }

        return lin;
      }

      let result = [], hash = #{{}}, i, length, item;

      for (i = 0, length = other.length; i < length; i++) {
        $hash_put(hash, other[i], true);
      }

      for (i = 0, length = self.length; i < length; i++) {
        item = self[i];
        if ($hash_delete(hash, item) !== undefined) {
          result.push(item);
        }
      }

      return result;
    }
  end

  def |(other)
    other = `convertToArray(other)`

    %x{
      // CRuby unions through a hash only when the combined size exceeds
      // the small-array limit (16); up to that the answer comes from
      // linear #eql? scans and #hash is never called.
      if (self.length + other.length <= 16) {
        let lin = [], li;

        for (li = 0; li < self.length; li++) {
          if (!ary_eql_scan(lin, self[li])) lin.push(self[li]);
        }

        for (li = 0; li < other.length; li++) {
          if (!ary_eql_scan(lin, other[li])) lin.push(other[li]);
        }

        return lin;
      }

      let hash = #{{}}, i, length, item;

      for (i = 0, length = self.length; i < length; i++) {
        $hash_put(hash, self[i], true);
      }

      for (i = 0, length = other.length; i < length; i++) {
        $hash_put(hash, other[i], true);
      }

      return hash.$keys();
    }
  end

  def *(other)
    return join(other.to_str) if other.respond_to? :to_str

    other = `$coerce_to(other, Opal.Integer, 'to_int')`

    if `other < 0`
      ::Kernel.raise ::ArgumentError, 'negative argument'
    end

    %x{
      let result = [],
          converted = #{to_a};

      for (let i = 0; i < other; i++) {
        result = result.concat(converted);
      }

      return result;
    }
  end

  def +(other)
    other = `convertToArray(other)`

    `self.concat(other)`
  end

  def -(other)
    other = `convertToArray(other)`

    return [] if `self.length === 0`
    return `self.slice(0)` if `other.length === 0`

    %x{
      // CRuby hashes the argument only when both arrays exceed the
      // small-array limit (16); otherwise the walk is a linear #eql?
      // scan and #hash is never called (the result keeps the receiver's
      // duplicates, as the hash path does).
      if (self.length <= 16 || other.length <= 16) {
        let lin = [], li;

        for (li = 0; li < self.length; li++)
          if (!ary_eql_scan(other, self[li])) lin.push(self[li]);

        return lin;
      }

      let result = [], hash = #{{}}, i, length, item;

      for (i = 0, length = other.length; i < length; i++) {
        $hash_put(hash, other[i], true);
      }

      for (i = 0, length = self.length; i < length; i++) {
        item = self[i];
        if ($hash_get(hash, item) === undefined) {
          result.push(item);
        }
      }

      return result;
    }
  end

  def <<(object)
    `$deny_frozen_access(self)`
    `self.push(object)`

    self
  end

  def <=>(other)
    if ::Array === other
      other = other.to_a
    elsif other.respond_to? :to_ary
      other = other.to_ary.to_a
    else
      return
    end

    %x{
      if (#{self} === #{other}) {
        return 0;
      }

      const count = Math.min(self.length, other.length);

      for (let i = 0; i < count; i++) {
        const tmp = #{`self[i]` <=> `other[i]`};

        if (tmp !== 0) {
          return tmp;
        }
      }

      return #{`self.length` <=> `other.length`};
    }
  end

  def ==(other)
    `arrayEqual(self, other, {}, false)`
  end

  %x{
    function $array_slice_range(self, index) {
      let size = self.length,
          exclude, from, to, result;

      exclude = index.excl;
      from    = index.begin === nil ? 0 : $coerce_to(index.begin, Opal.Integer, 'to_int');
      to      = index.end === nil ? -1 : $coerce_to(index.end, Opal.Integer, 'to_int');

      if (from < 0) {
        from += size;

        if (from < 0) {
          return nil;
        }
      }

      if (index.excl_rev && index.begin !== nil) {
        from += 1;
      }

      if (from > size) {
        return nil;
      }

      if (to < 0) {
        to += size;

        if (to < 0) {
          return [];
        }
      }

      if (!exclude || index.end === nil) {
        to += 1;
      }

      result = self.slice(from, to);
      return result;
    }

    function $array_slice_arithmetic_seq(self, index) {
      let array, out = [], i = 0, pseudorange;

      if (index.step < 0) {
        pseudorange = {
          begin: index.range.end,
          end: index.range.begin,
          excl: false,
          excl_rev: index.range.excl
        };
        array = $array_slice_range(self, pseudorange).$reverse();
      }
      else {
        array = $array_slice_range(self, index.range);
      }

      while (i < array.length) {
        out.push(array[i]);
        i += Math.abs(index.step);
      }

      return out;
    }

    function $array_slice_index_length(self, index, length) {
      let size = self.length,
          exclude, from, to, result;

      index = $coerce_to(index, Opal.Integer, 'to_int');

      if (index < 0) {
        index += size;

        if (index < 0) {
          return nil;
        }
      }

      if (length === undefined) {
        if (index >= size || index < 0) {
          return nil;
        }

        return self[index];
      }
      else {
        length = $coerce_to(length, Opal.Integer, 'to_int');

        if (length < 0 || index > size || index < 0) {
          return nil;
        }

        result = self.slice(index, index + length);
      }
      return result;
    }
  }

  def [](index, length = undefined)
    %x{
      if (index.$$is_range) {
        return $array_slice_range(self, index);
      }
      else if (index.$$is_arithmetic_seq) {
        return $array_slice_arithmetic_seq(self, index);
      }
      else {
        return $array_slice_index_length(self, index, length);
      }
    }
  end

  def []=(index, value, extra = undefined)
    `$deny_frozen_access(self)`

    data = nil
    %x{
      let i, size = self.length;

      if (index.$$is_range) {
        if (value.$$is_array)
          data = #{value.to_a};
        else if (#{value.respond_to? :to_ary})
          data = #{value.to_ary.to_a};
        else
          data = [value];

        let exclude = index.excl,
            from    = index.begin === nil ? 0 : $coerce_to(index.begin, Opal.Integer, 'to_int'),
            to      = index.end === nil ? -1 : $coerce_to(index.end, Opal.Integer, 'to_int');

        if (from < 0) {
          from += size;

          if (from < 0) {
            #{::Kernel.raise ::RangeError, "#{index.inspect} out of range"};
          }
        }

        if (to < 0) {
          to += size;
        }

        if (!exclude || index.end === nil) {
          to += 1;
        }

        if (from > size) {
          for (i = size; i < from; i++) {
            self[i] = nil;
          }
        }

        if (to < 0) {
          self.splice(from, 0, ...data);
        }
        else {
          self.splice(from, to - from, ...data);
        }

        return value;
      } else {
        if (extra === undefined) {
          #{length = 1}
        } else {
          length = value;
          value  = extra;

          if (value.$$is_array)
            data = #{value.to_a};
          else if (#{value.respond_to? :to_ary})
            data = #{value.to_ary.to_a};
          else
            data = [value];
        }

        let old;

        index  = $coerce_to(index, Opal.Integer, 'to_int');
        length = $coerce_to(length, Opal.Integer, 'to_int');

        if (index < 0) {
          old    = index;
          index += size;

          if (index < 0) {
            #{::Kernel.raise ::IndexError, "index #{`old`} too small for array; minimum #{`-self.length`}"};
          }
        }

        if (length < 0) {
          #{::Kernel.raise ::IndexError, "negative length (#{length})"}
        }

        if (index > size) {
          for (i = size; i < index; i++) {
            self[i] = nil;
          }
        }

        if (extra === undefined) {
          self[index] = value;
        }
        else {
          self.splice(index, length, ...data);
        }

        return value;
      }
    }
  end

  def any?(pattern = undefined, &block)
    %x{
      if (self.length === 0) return false;

      // A special optimized fastpath for Array#any? if no argument
      // or block is given. Since Array#any? in this form is often
      // used instead of !Array#empty?, and Enumerable#any? uses
      // closure exceptions, this shortpath may provide some
      // optimization gains.
      if (pattern == null && !#{block_given?}) {
        for (let i = 0; i < self.length; i++) {
          if ($truthy(self[i])) return true;
        }
        return false;
      }
    }

    # For other cases, defer to Enumerable#any?
    super
  end

  def assoc(object)
    %x{
      // (CRuby probes non-Array elements through #to_ary and compares
      // against the converted array - a nil answer means the element is
      // not a candidate; the converted array is what gets returned)
      for (let i = 0, length = self.length, item, head; i < length; i++) {
        item = self[i];

        if (!item.$$is_array) {
          item = $coerce_to_or_nil(item, Opal.Array, 'to_ary');
          if (item === nil || item === undefined) continue;
        }

        if (item.length && (head = item[0], #{`head` == object}))
          return item;
      }

      return nil;
    }
  end

  def at(index)
    %x{
      index = $coerce_to(index, Opal.Integer, 'to_int')

      if (index < 0) {
        index += self.length;
      }

      if (index < 0 || index >= self.length) {
        return nil;
      }

      return self[index];
    }
  end

  def bsearch_index(&block)
    return enum_for :bsearch_index unless block_given?

    %x{
      let min = 0,
          max = self.length,
          mid,
          val,
          ret,
          smaller = false,
          satisfied = nil;

      while (min < max) {
        mid = min + Math.floor((max - min) / 2);
        val = self[mid];
        ret = $yield1(block, val);

        if (ret === true) {
          satisfied = mid;
          smaller = true;
        }
        else if (ret === false || ret === nil) {
          smaller = false;
        }
        else if (ret.$$is_number) {
          if (ret === 0) { return mid; }
          smaller = (ret < 0);
        }
        else {
          #{::Kernel.raise ::TypeError, "wrong argument type #{`ret`.class} (must be numeric, true, false or nil)"}
        }

        if (smaller) { max = mid; } else { min = mid + 1; }
      }

      return satisfied;
    }
  end

  def bsearch(&block)
    return enum_for :bsearch unless block_given?

    index = bsearch_index(&block)

    %x{
      if (index != null && index.$$is_number) {
        return self[index];
      } else {
        return index;
      }
    }
  end

  def cycle(n = nil, &block)
    unless block_given?
      return enum_for(:cycle, n) do
        if n.nil?
          # (CRuby's cycle_size: an empty receiver answers 0 even with no
          # count - only a non-empty one cycles forever)
          enumerator_size == 0 ? 0 : ::Float::INFINITY
        else
          n = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
          n > 0 ? enumerator_size * n : 0
        end
      end
    end

    return if empty? || n == 0

    %x{
      let i, length, value;

      if (n === nil) {
        while (true) {
          for (i = 0, length = self.length; i < length; i++) {
            value = $yield1(block, self[i]);
          }
        }
      }
      else {
        n = $coerce_to_or_raise(n, Opal.Integer, "to_int");
        if (n <= 0) {
          return self;
        }

        while (n > 0) {
          for (i = 0, length = self.length; i < length; i++) {
            value = $yield1(block, self[i]);
          }

          n--;
        }
      }
    }

    self
  end

  def clear
    `$deny_frozen_access(self)`

    `self.splice(0, self.length)`

    self
  end

  def count(object = undefined, &block)
    %x{
      // Counting every element is just the size; only an argument or a block
      // needs Enumerable#count.
      if (object === undefined && block === nil) return self.length;
      return $send2(self, $find_super(self, 'count', self['$count'], false, true), 'count', [object], block);
    }
  end

  def initialize_copy(other)
    replace other
  end

  def collect(&block)
    return enum_for(:collect) { size } unless block_given?

    %x{
      const result = [];

      for (let i = 0; i < self.length; i++) {
        const value = $yield1(block, self[i]);
        result[i] = value;
      }

      return result;
    }
  end

  def collect!(&block)
    return enum_for(:collect!) { size } unless block_given?

    %x{
      $deny_frozen_access(self);

      for (let i = 0; i < self.length; i++) {
        const value = $yield1(block, self[i]);
        self[i] = value;
      }
    }

    self
  end

  %x{
    function binomial_coefficient(n, k) {
      if (n === k || k === 0) {
        return 1;
      }

      if (k > 0 && n > k) {
        return binomial_coefficient(n - 1, k - 1) + binomial_coefficient(n - 1, k);
      }

      return 0;
    }
  }

  def combination(n)
    num = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
    return enum_for(:combination, num) { `binomial_coefficient(#{self}.length, num)` } unless block_given?

    %x{
      let i, length, stack, chosen, lev, done, next;

      if (num === 0) {
        #{yield []}
      } else if (num === 1) {
        for (i = 0, length = self.length; i < length; i++) {
          #{yield `[self[i]]`}
        }
      }
      else if (num === self.length) {
        #{yield `self.slice(0)`}
      }
      else if (num >= 0 && num < self.length) {
        stack = [];
        for (i = 0; i <= num + 1; i++) {
          stack.push(0);
        }

        chosen = [];
        lev = 0;
        done = false;
        stack[0] = -1;

        while (!done) {
          chosen[lev] = self[stack[lev+1]];
          while (lev < num - 1) {
            lev++;
            next = stack[lev+1] = stack[lev] + 1;
            chosen[lev] = self[next];
          }
          #{ yield `chosen.slice(0)` }
          lev++;
          do {
            done = (lev === 0);
            stack[lev]++;
            lev--;
          } while ( stack[lev+1] + num === self.length + lev + 1 );
        }
      }
    }
    self
  end

  def repeated_combination(n)
    num = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`

    unless block_given?
      return enum_for(:repeated_combination, num) { `binomial_coefficient(self.length + num - 1, num)` }
    end

    %x{
      function iterate(max, from, buffer, self) {
        if (buffer.length == max) {
          const copy = buffer.slice(0);
          #{yield `copy`}
          return;
        }
        for (let i = from; i < self.length; i++) {
          buffer.push(self[i]);
          iterate(max, i, buffer, self);
          buffer.pop();
        }
      }

      if (num >= 0) {
        iterate(num, 0, [], self);
      }
    }
    self
  end

  def compact
    %x{
      const result = [];

      for (let i = 0, length = self.length, item; i < length; i++) {
        item = self[i];
        if (item !== nil && item != null) {
          result.push(item);
        }
      }

      return result;
    }
  end

  def compact!
    %x{
      $deny_frozen_access(self);

      let original = self.length, i2 = 0, item;

      for (let i = 0; i < original; i++) {
        item = self[i];
        if (item !== nil && item != null) self[i2++] = item;
      }

      if (i2 === original) return nil;
      self.length = i2;
      return self;
    }
  end

  def concat(*others)
    `$deny_frozen_access(self)`

    others = others.map do |other|
      `other = convertToArray(other)`

      if other.equal?(self)
        other = other.dup
      end

      other
    end

    others.each do |other|
      %x{
        for (let i = 0, length = other.length; i < length; i++) {
          self.push(other[i]);
        }
      }
    end

    self
  end

  def delete(object)
    %x{
      const original = self.length;

      // two plain strings or numbers answer == as identity, so the scan can
      // skip the dispatch
      const plain = typeof object === 'string' || typeof object === 'number';

      for (let i = 0, length = original; i < length; i++) {
        const item = self[i];
        let same;

        if (plain && (typeof item === 'string' || typeof item === 'number')) {
          same = item === object;
        } else {
          same = $eqeq(item, object);
        }

        if (same) {
          $deny_frozen_access(self);

          self.splice(i, 1);

          length--;
          i--;
        }
      }

      if (self.length === original) {
        if (#{block_given?}) {
          return #{yield};
        }
        return nil;
      }
      return object;
    }
  end

  def delete_at(index)
    %x{
      $deny_frozen_access(self);

      index = $coerce_to(index, Opal.Integer, 'to_int');

      if (index < 0) {
        index += self.length;
      }

      if (index < 0 || index >= self.length) {
        return nil;
      }

      const result = self[index];

      self.splice(index, 1);

      return result;
    }
  end

  def delete_if(&block)
    return enum_for(:delete_if) { size } unless block_given?
    %x{
      $deny_frozen_access(self);

      filterIf(self, $falsy, block)
    }
    self
  end

  def difference(*arrays)
    %x{
      let result = self.$to_a()['$dup']();
      for (let i = 0; i < arrays.length; i++) result = result['$-'](arrays[i]);
      return result;
    }
  end

  def dig(idx, *idxs)
    item = self[idx]

    %x{
      if (item === nil || idxs.length === 0) {
        return item;
      }
    }

    unless item.respond_to?(:dig)
      ::Kernel.raise ::TypeError, "#{item.class} does not have #dig method"
    end

    item.dig(*idxs)
  end

  def drop(number)
    %x{
      number = $coerce_to(number, Opal.Integer, 'to_int');

      if (number < 0) {
        #{::Kernel.raise ::ArgumentError}
      }

      return self.slice(number);
    }
  end

  def dup
    %x{
      if (self.$$class === Opal.Array &&
          self.$$class.$allocate.$$pristine &&
          self.$copy_instance_variables.$$pristine &&
          self.$initialize_dup.$$pristine) {
        return self.slice(0);
      }
    }

    super
  end

  def each(&block)
    return enum_for(:each) { size } unless block_given?

    %x{
      for (let i = 0; i < self.length; i++) {
        $yield1(block, self[i]);
      }
    }

    self
  end

  def each_index(&block)
    return enum_for(:each_index) { size } unless block_given?

    %x{
      for (let i = 0; i < self.length; i++) {
        $yield1(block, i);
      }
    }

    self
  end

  def empty?
    `self.length === 0`
  end

  def eql?(other)
    `arrayEqual(self, other, {}, true)`
  end

  def fetch(index, defaults = undefined, &block)
    %x{
      const original = index;

      index = $coerce_to(index, Opal.Integer, 'to_int');

      if (index < 0) {
        index += self.length;
      }

      if (index >= 0 && index < self.length) {
        return self[index];
      }

      if (block !== nil && defaults != null) {
        #{warn('warning: block supersedes default value argument')}
      }

      if (block !== nil) {
        return block(original);
      }

      if (defaults != null) {
        return defaults;
      }

      if (self.length === 0) {
        #{::Kernel.raise ::IndexError, "index #{`original`} outside of array bounds: 0...0"}
      }
      else {
        #{::Kernel.raise ::IndexError, "index #{`original`} outside of array bounds: -#{`self.length`}...#{`self.length`}"};
      }
    }
  end

  # Every index goes through fetch, so the to_int coercion, the IndexError
  # message and the block-as-default come from there; fetch_values itself
  # takes no default value argument (CRuby 4.0 leaves `default:` a plain
  # positional ifnone for fetch, and rejects it here).
  def fetch_values(*index, &block)
    %x{
      var result = [];
      for (var i = 0, length = index.length; i < length; i++) {
        result.push(Opal.send(self, 'fetch', [index[i]], block === nil ? null : block));
      }
      return result;
    }
  end

  def fill(*args, &block)
    %x{
      $deny_frozen_access(self);

      let i, length, value;
    }

    if block
      if `args.length > 2`
        ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{args.length} for 0..2)"
      end

      one, two = args
    else
      if `args.length == 0`
        ::Kernel.raise ::ArgumentError, 'wrong number of arguments (0 for 1..3)'
      elsif `args.length > 3`
        ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{args.length} for 1..3)"
      end

      obj, one, two = args
    end

    if ::Range === one
      ::Kernel.raise ::TypeError, 'length invalid with range' if two

      left   = `one.begin === nil ? 0 : $coerce_to(one.begin, Opal.Integer, 'to_int')`
      `left += this.length` if `left < 0`
      ::Kernel.raise ::RangeError, "#{one.inspect} out of range" if `left < 0`

      right = `one.end === nil ? -1 : $coerce_to(one.end, Opal.Integer, 'to_int')`
      `right += this.length` if `right < 0`
      `right += 1` unless one.exclude_end?

      return self if `right <= left`
    elsif one
      left   = `$coerce_to(one, Opal.Integer, 'to_int')`
      `left += this.length` if `left < 0`
      left   = 0 if `left < 0`

      if two
        right = `$coerce_to(two, Opal.Integer, 'to_int')`

        return self if `right == 0`

        `right += left`
      else
        right = `this.length`
      end
    else
      left  = 0
      right = `this.length`
    end

    if `left > this.length`
      %x{
        for (i = this.length; i < right; i++) {
          self[i] = nil;
        }
      }
    end

    if `right > this.length`
      `this.length = right`
    end

    if block
      %x{
        for (length = this.length; left < right; left++) {
          value = block(left);
          self[left] = value;
        }
      }
    else
      %x{
        for (length = this.length; left < right; left++) {
          self[left] = #{obj};
        }
      }
    end

    self
  end

  def first(count = undefined)
    %x{
      if (count == null) {
        return self.length === 0 ? nil : self[0];
      }

      count = $coerce_to(count, Opal.Integer, 'to_int');

      if (count < 0) {
        #{::Kernel.raise ::ArgumentError, 'negative array size'};
      }

      return self.slice(0, count);
    }
  end

  def flatten(level = undefined)
    %x{
      function _flatten(array, level) {
        let result = [],
            i, length,
            item, ary;

        array = #{`array`.to_a};

        for (i = 0, length = array.length; i < length; i++) {
          item = array[i];

          if (!$respond_to(item, '$to_ary', true)) {
            result.push(item);
            continue;
          }

          ary = #{`item`.to_ary};

          if (ary === nil) {
            result.push(item);
            continue;
          }

          if (!ary.$$is_array) {
            #{::Kernel.raise ::TypeError, "can't convert #{`ary`.class} into Array (#{`ary`.class}#to_ary gives #{`ary`.class})"};
          }

          if (ary === self || ary === array) {
            #{::Kernel.raise ::ArgumentError, 'tried to flatten recursive array'};
          }

          switch (level) {
          case undefined:
            fast_push(result, _flatten(ary));
            break;
          case 0:
            result.push(ary);
            break;
          default:
            fast_push(result, _flatten(ary, level - 1));
          }
        }
        return result;
      }

      if (level !== undefined) {
        level = $coerce_to(level, Opal.Integer, 'to_int');
      }

      return _flatten(self, level);
    }
  end

  def flatten!(level = undefined)
    %x{
      $deny_frozen_access(self);

      const flattened = #{flatten level};

      if (self.length == flattened.length) {
        let i, length;
        for (i = 0, length = self.length; i < length; i++) {
          if (self[i] !== flattened[i]) {
            break;
          }
        }

        if (i == length) {
          return nil;
        }
      }

      #{replace `flattened`};
    }

    self
  end

  def freeze
    return self if frozen?

    `$freeze(self)`
  end

  def hash
    %x{
      // $hash_ids is the chain of structures being hashed (push/pop), shared
      // with Hash#hash and Struct#hash. A structure that contains a cycle
      // hashes to $cyclic_hash, and that value propagates up: it is what
      // keeps eql? structures hashing equal (rec.hash == [[rec]].hash)
      // without ever calling eql?, so hashing a cyclic structure never
      // sends eql? to an unrelated type. CRuby collapses cyclic
      // structures the same way.
      let result = $opal32_init(),
          hash_id = self.$object_id(),
          item, i, h;

      for (i = 0; i < $hash_ids.length; i++) {
        if ($hash_ids[i] === hash_id) return $cyclic_hash;
      }

      result = $opal32_add(result, 0xA);
      result = $opal32_add(result, self.length);

      try {
        $hash_ids.push(hash_id);

        for (i = 0; i < self.length; i++) {
          item = self[i];
          h = item.$hash();
          if (h === $cyclic_hash) return $cyclic_hash;
          result = $opal32_add(result, h);
        }

        return result;
      } finally {
        $hash_ids.pop();
      }
    }
  end

  def include?(member)
    %x{
      for (let i = 0, length = self.length; i < length; i++) {
        if ($eqeq(self[i], member)) {
          return true;
        }
      }

      return false;
    }
  end

  # (CRuby's Array owns find_index and defines index as its alias - the
  # Method#== spec pins the shared definition body)
  def find_index(object = undefined, &block)
    %x{
      let i, length, value;

      if (object != null && block !== nil) {
        #{warn('warning: given block not used')}
      }

      if (object != null) {
        for (i = 0, length = self.length; i < length; i++) {
          if (#{`self[i]` == object}) {
            return i;
          }
        }
      }
      else if (block !== nil) {
        for (i = 0; i < self.length; i++) {
          value = block(self[i]);

          if (value !== false && value !== nil) {
            return i;
          }
        }
      }
      else {
        return #{enum_for :find_index};
      }

      return nil;
    }
  end

  alias index find_index

  def insert(index, *objects)
    %x{
      $deny_frozen_access(self);

      index = $coerce_to(index, Opal.Integer, 'to_int');

      if (objects.length > 0) {
        if (index < 0) {
          index += self.length + 1;

          if (index < 0) {
            #{ ::Kernel.raise ::IndexError, "#{index} is out of bounds" };
          }
        }
        if (index > self.length) {
          for (let i = self.length; i < index; i++) {
            self.push(nil);
          }
        }

        self.splice(index, 0, ...objects);
      }
    }

    self
  end

  `var inspect_stack = []`

  def inspect
    %x{
      let result = [],
      id = #{__id__},
      pushed = true;
    }

    begin
      %x{
        if (inspect_stack.includes(id)) {
          pushed = false;
          return '[...]';
        }
        inspect_stack.push(id)

        for (let i = 0, length = self.length; i < length; i++) {
          const item = #{self[`i`]};

          result.push(#{Opal.inspect(`item`)});
        }

        return '[' + result.join(', ') + ']';
      }
      nil
    ensure
      `if (pushed) inspect_stack.pop()`
    end
  end

  def intersection(*arrays)
    %x{
      if (arrays.length === 0) {
        return #{to_a.dup};
      }
      arrays = arrays.map(convertToArray);
      if (self.length === 0) {
        return [];
      }
    }

    arrays = arrays.sort_by(&:length)
    # When self is the smallest among the arrays
    if `self.length < arrays[0].length`
      return arrays.reduce(self, &:&)
    end

    # First, calculate intersection of argument arrays.
    # Array#& is faster when the argument size is small.
    # So `largest & shortest & second_shortest & ...` would be the fastest.
    largest = `arrays.pop()`
    intersection_of_args = arrays.reduce(largest, &:&)

    # self array must come last to maintain the order
    self & intersection_of_args
  end

  def intersect?(other)
    %x{
      let small, large, hash = #{{}}, i, length;
      if (self.length < other.length) {
        small = self;
        large = other;
      } else {
        small = other;
        large = self;
      }

      for (i = 0, length = small.length; i < length; i++) {
        $hash_put(hash, small[i], true);
      }

      for (i = 0, length = large.length; i < length; i++) {
        if ($hash_get(hash, large[i])) {
          return true;
        }
      }
      return false;
    }
  end

  def join(sep = nil)
    if `sep === nil && $gvars[','] !== nil && $gvars[','] !== undefined`
      # (CRuby warns when join takes its separator from $, - both the
      # zero-argument and the explicit nil shape; a passed separator
      # never warns)
      ::Kernel.warn 'warning: $, is set to non-nil value'
    end

    %x{
      // CRuby concatenates the parts through the append protocol, so the
      // answer carries the encodings' fold (Encoding.compatible? rules):
      // the first tagged part starts it, an ASCII-only part never changes
      // it, a non-ASCII part takes over its tag, and two non-ASCII parts
      // in different encodings raise Encoding::CompatibilityError. The
      // separator joins the fold only between elements, and an empty
      // Array answers a US-ASCII string. A plain JavaScript answer
      // carries no tag (UTF-8), so only a foreign fold needs re-tagging.
      let enc = null, nonAscii = false;

      function join_fold(s) {
        const e = s.$encoding();
        if (e === nil || e === undefined)
          return; // boot: the Encoding model is not up yet

        const chars = typeof s === 'string' ? s : s.valueOf();
        const ascii = !/[^\x00-\x7f]/.test(chars);

        if (enc === null) {
          enc = e;
          nonAscii = !ascii;
        } else if (ascii) {
          // (two ASCII-only parts keep the accumulator's tag)
        } else if (!nonAscii || enc.name === e.name) {
          enc = e;
          nonAscii = true;
        } else {
          $raise(Opal.Encoding['$const_get']('CompatibilityError'),
            'incompatible character encodings: ' + enc.name + ' and ' + e.name);
        }
      }

      // CRuby's number to_s answers carry their own 7-bit tag but never
      // move the fold, and a plain JavaScript number joins as ASCII
      // anyway, so the fold loop skips numbers.
      function join_tagged(joined) {
        if (enc && enc.name !== 'UTF-8') return Opal.str(joined, enc);
        return joined;
      }

      if (self.length === 0) {
        const us_ascii = Opal.Encoding && Opal.Encoding['$const_get'] ?
          Opal.Encoding['$const_get']('US_ASCII') : null;
        return us_ascii ? Opal.str('', us_ascii) : '';
      }

      let sep_str = '';
      if (sep !== nil && sep !== undefined) {
        sep_str = $coerce_to_or_raise(sep, Opal.String, 'to_str');
      } else if ($gvars[','] !== nil && $gvars[','] !== undefined) {
        // (both the zero-argument and the explicit nil shape take the
        // separator from $,)
        sep_str = $coerce_to_or_raise($gvars[','], Opal.String, 'to_str');
      }

      // Fast path: an array of plain strings and numbers needs no coercion
      // protocol and no second array, native join does it in one pass.
      let plain = true;

      for (let i = 0, length = self.length; i < length; i++) {
        const item = self[i];

        if (!(item.$$is_string || item.$$is_number)) {
          plain = false;
          break;
        }

        if (item.$$is_string)
          join_fold(item);
      }

      if (plain) {
        if (self.length > 1 && sep_str !== '')
          join_fold(sep_str);
        return join_tagged(self.join(typeof sep_str === 'string' ? sep_str : sep_str.toString()));
      }

      const result = [];
      let i, length, item, tmp;

      for (i = 0, length = self.length; i < length; i++) {
        item = self[i];

        // Fast path: native strings and numbers need no coercion protocol;
        // Array#join stringifies them the same way to_str/to_s would.
        if (item.$$is_string || item.$$is_number) {
          if (item.$$is_string)
            join_fold(item);
          result.push(item);

          continue;
        }

        if ($respond_to(item, '$to_str')) {
          tmp = #{`item`.to_str};

          if (tmp !== nil) {
            tmp = #{`tmp`.to_s};
            join_fold(tmp);
            result.push(tmp);

            continue;
          }
        }

        if ($respond_to(item, '$to_ary')) {
          tmp = #{`item`.to_ary};

          if (tmp === self) {
            #{::Kernel.raise ::ArgumentError};
          }

          if (tmp !== nil) {
            // (the recursion gets the resolved separator, as CRuby's C
            // join_wsep does - $, is looked up and warned about once)
            tmp = tmp.$join(sep_str);
            join_fold(tmp);
            result.push(tmp);

            continue;
          }
        }

        if ($respond_to(item, '$to_s')) {
          tmp = #{`item`.to_s};

          if (tmp !== nil) {
            join_fold(tmp);
            result.push(tmp);

            continue;
          }
        }

        #{::Kernel.raise ::NoMethodError.new("#{Opal.inspect(item)} doesn't respond to #to_str, #to_ary or #to_s", 'to_str')};
      }

      if (result.length > 1 && sep_str !== '')
        join_fold(sep_str);

      return join_tagged(result.join(typeof sep_str === 'string' ? sep_str : sep_str.toString()));
    }
  end

  def keep_if(&block)
    return enum_for(:keep_if) { size } unless block_given?
    %x{
      $deny_frozen_access(self);

      filterIf(self, $truthy, block)
    }
    self
  end

  def last(count = undefined)
    %x{
      if (count == null) {
        return self.length === 0 ? nil : self.at(-1);
      }

      count = $coerce_to(count, Opal.Integer, 'to_int');

      if (count < 0) {
        #{::Kernel.raise ::ArgumentError, 'negative array size'};
      }

      if (count > self.length) {
        count = self.length;
      }

      return self.slice(self.length - count);
    }
  end

  def length
    `self.length`
  end

  def max(n = undefined, &block)
    # walking the Array directly skips the Enumerator Enumerable#max would
    # build, and the block wrapper it yields through
    if `n === undefined && block === nil`
      %x{
        let result, value;

        for (let i = 0, length = self.length; i < length; i++) {
          const item = self[i];

          if (result === undefined) {
            result = item;
            continue;
          }

          value = item['$<=>'](result);

          if (value === nil) {
            #{::Kernel.raise ::ArgumentError, 'comparison failed'};
          }

          if (value > 0) {
            result = item;
          }
        }

        return result ?? nil;
      }
    end

    each.max(n, &block)
  end

  def min(n = nil, &block)
    if `(n === undefined || n === nil) && block === nil`
      %x{
        let result, value;

        for (let i = 0, length = self.length; i < length; i++) {
          const item = self[i];

          if (result === undefined) {
            result = item;
            continue;
          }

          // the same comparison Opal.compare does, with its message, but
          // without a call per element
          value = item['$<=>'](result);

          if (value === nil) {
            #{::Kernel.raise ::ArgumentError, "comparison of #{`item`.class} with #{`result`.class} failed"};
          }

          if (value < 0) {
            result = item;
          }
        }

        return result ?? nil;
      }
    end

    each.min(n, &block)
  end

  %x{
    // Returns the product of from, from-1, ..., from - how_many + 1.
    function descending_factorial(from, how_many) {
      let count = how_many >= 0 ? 1 : 0;
      while (how_many) {
        count *= from;
        from--;
        how_many--;
      }
      return count;
    }
  }

  def permutation(num = undefined, &block)
    unless block_given?
      return enum_for(:permutation, num) do
        `descending_factorial(self.length, num === undefined ? self.length : num)`
      end
    end

    %x{
      let permute, offensive, output;

      if (num === undefined) {
        num = self.length;
      }
      else {
        num = $coerce_to(num, Opal.Integer, 'to_int');
      }

      if (num < 0 || self.length < num) {
        // no permutations, yield nothing
      }
      else if (num === 0) {
        // exactly one permutation: the zero-length array
        #{ yield [] }
      }
      else if (num === 1) {
        // this is a special, easy case
        for (let i = 0; i < self.length; i++) {
          #{ yield `[self[i]]` }
        }
      }
      else {
        // this is the general case
        #{ perm = Array.new(num) };
        #{ used = Array.new(`self.length`, false) };

        permute = function(num, perm, index, used, blk) {
          self = this;
          for (let i = 0; i < self.length; i++) {
            if(#{ !used[`i`] }) {
              perm[index] = i;
              if(index < num - 1) {
                used[i] = true;
                permute.call(self, num, perm, index + 1, used, blk);
                used[i] = false;
              }
              else {
                output = [];
                for (let j = 0; j < perm.length; j++) {
                  output.push(self[perm[j]]);
                }
                $yield1(blk, output);
              }
            }
          }
        }

        if (#{block_given?}) {
          // offensive (both definitions) copy.
          offensive = self.slice(0);
          permute.call(offensive, num, perm, 0, used, block);
        }
        else {
          permute.call(self, num, perm, 0, used, block);
        }
      }
    }

    self
  end

  def repeated_permutation(n)
    num = `$coerce_to_or_raise(n, Opal.Integer, "to_int")`
    return enum_for(:repeated_permutation, num) { num >= 0 ? size**num : 0 } unless block_given?

    %x{
      function iterate(max, buffer, self) {
        if (buffer.length == max) {
          const copy = buffer.slice(0);
          #{yield `copy`}
          return;
        }
        for (let i = 0; i < self.length; i++) {
          buffer.push(self[i]);
          iterate(max, buffer, self);
          buffer.pop();
        }
      }

      iterate(num, [], self.slice(0));
    }

    self
  end

  def pop(count = undefined)
    `$deny_frozen_access(self)`

    if `count === undefined`
      return if `self.length === 0`
      return `self.pop()`
    end

    count = `$coerce_to(count, Opal.Integer, 'to_int')`

    if `count < 0`
      ::Kernel.raise ::ArgumentError, 'negative array size'
    end

    return [] if `self.length === 0`

    if `count === 1`
      `[self.pop()]`
    elsif `count > self.length`
      `self.splice(0, self.length)`
    else
      `self.splice(self.length - count, self.length)`
    end
  end

  def product(*args, &block)
    %x{
      let result = #{block_given?} ? null : [],
          n = args.length + 1,
          counters = new Array(n),
          lengths  = new Array(n),
          arrays   = new Array(n),
          i, m, subarray, len, resultlen = 1;

      arrays[0] = self;
      for (i = 1; i < n; i++) {
        arrays[i] = $coerce_to(args[i - 1], #{::Array}, 'to_ary');
      }

      for (i = 0; i < n; i++) {
        len = arrays[i].length;
        if (len === 0) {
          return result || self;
        }
        resultlen *= len;
        if (resultlen > 2147483647) {
          #{::Kernel.raise ::RangeError, 'too big to product'}
        }
        lengths[i] = len;
        counters[i] = 0;
      }

      outer_loop: for (;;) {
        subarray = [];
        for (i = 0; i < n; i++) {
          subarray.push(arrays[i][counters[i]]);
        }
        if (result) {
          result.push(subarray);
        } else {
          #{yield `subarray`}
        }
        m = n - 1;
        counters[m]++;
        while (counters[m] === lengths[m]) {
          counters[m] = 0;
          if (--m < 0) break outer_loop;
          counters[m]++;
        }
      }

      return result || self;
    }
  end

  def push(*objects)
    %x{
      $deny_frozen_access(self);

      fast_push(self, objects);
    }

    self
  end

  def rassoc(object)
    %x{
      // (non-Array elements go through #to_ary as in #assoc)
      for (let i = 0, length = self.length, item; i < length; i++) {
        item = self[i];

        if (!item.$$is_array) {
          item = $coerce_to_or_nil(item, Opal.Array, 'to_ary');
          if (item === nil || item === undefined) continue;
        }

        if (item.length && item[1] !== undefined) {
          if (#{`item[1]` == object})
            return item;
        }
      }

      return nil;
    }
  end

  # Ruby 4.0: find the last matching element by walking from the end; the
  # ifnone argument follows Enumerable#detect's protocol.
  def rfind(if_none = undefined, &block)
    return enum_for :rfind, if_none unless block_given?

    %x{
      for (let i = self.length - 1; i >= 0; i--) {
        // the block may grow or shrink the array during the walk, and CRuby
        // rechecks the size at every step
        if (i > self.length - 1) i = self.length - 1;
        if (i < 0) break;

        let value = self[i];
        if ($truthy($yield1(block, value))) return value;
      }

      if (if_none === undefined || if_none === nil) return nil;
      return Opal.send(if_none, 'call');
    }
  end

  def reject(&block)
    return enum_for(:reject) { size } unless block_given?

    %x{
      const result = [];

      for (let i = 0, value; i < self.length; i++) {
        value = block(self[i]);

        if (value === false || value === nil) {
          result.push(self[i]);
        }
      }
      return result;
    }
  end

  def reject!(&block)
    return enum_for(:reject!) { size } unless block_given?

    `$deny_frozen_access(self)`

    original = length
    delete_if(&block)

    unless length == original
      self
    end
  end

  def replace(other)
    `$deny_frozen_access(self)`

    other = `convertToArray(other)`

    %x{
      if (self.length > 0) self.splice(0, self.length);
      fast_push(self, other);
    }

    self
  end

  def reverse
    %x{
      // slice alone keeps any hole where it is, and swapping in place beats
      // Array#reverse, which runs the generic spec algorithm
      const result = self.slice(0);

      for (let i = 0, j = result.length - 1; i < j; i++, j--) {
        const item = result[i];
        result[i] = result[j];
        result[j] = item;
      }

      return result;
    }
  end

  def reverse!
    `$deny_frozen_access(self)`

    `self.reverse()`
  end

  def reverse_each(&block)
    return enum_for(:reverse_each) { size } unless block_given?

    %x{
      for (let i = self.length - 1; i >= 0; i--) {
        $yield1(block, self[i]);
      }
    }
    self
  end

  def rindex(object = undefined, &block)
    %x{
      let i, value;

      if (object != null && block !== nil) {
        #{warn('warning: given block not used')}
      }

      if (object != null) {
        for (i = self.length - 1; i >= 0; i--) {
          if (i >= self.length) {
            break;
          }
          if (#{`self[i]` == `object`}) {
            return i;
          }
        }
      }
      else if (block !== nil) {
        for (i = self.length - 1; i >= 0; i--) {
          if (i >= self.length) {
            break;
          }

          value = block(self[i]);

          if (value !== false && value !== nil) {
            return i;
          }
        }
      }
      else if (object == null) {
        return #{enum_for :rindex};
      }

      return nil;
    }
  end

  def rotate(n = 1)
    %x{
      const length = self.length;

      if (length <= 1) {
        return self.slice(0);
      }

      n = $coerce_to(n, Opal.Integer, 'to_int');

      let idx = n % length;
      if (idx < 0) idx += length;
      if (idx === 0) return self.slice(0);

      return self.slice(idx).concat(self.slice(0, idx));
    }
  end

  def rotate!(cnt = 1)
    %x{
      $deny_frozen_access(self);

      const length = self.length;
      if (length <= 1) return self;

      cnt = $coerce_to(cnt, Opal.Integer, 'to_int');

      let n = cnt % length;
      if (n < 0) n += length;
      if (n === 0) return self;

      // Left-rotate by n in place with three reversals (no allocation).
      reverseRange(self, 0, n - 1);
      reverseRange(self, n, length - 1);
      reverseRange(self, 0, length - 1);

      return self;
    }
  end

  class self::SampleRandom
    def initialize(rng)
      @rng = rng
    end

    def rand(size)
      random = `$coerce_to(#{@rng.rand(size)}, Opal.Integer, 'to_int')`
      ::Kernel.raise ::RangeError, 'random value must be >= 0' if `random < 0`
      ::Kernel.raise ::RangeError, 'random value must be less than Array size' unless `random < size`

      random
    end
  end

  def sample(count = undefined, options = undefined)
    return at ::Kernel.rand(`self.length`) if `count === undefined`

    if `options === undefined`
      if (o = `$coerce_to_or_nil(count, Opal.Hash, "to_hash")`)
        options = o
        count = nil
      else
        options = nil
        count = `$coerce_to(count, Opal.Integer, 'to_int')`
      end
    else
      count = `$coerce_to(count, Opal.Integer, 'to_int')`
      options = `$coerce_to(options, Opal.Hash, 'to_hash')`
    end

    if count && `count < 0`
      ::Kernel.raise ::ArgumentError, 'count must be greater than 0'
    end

    rng = options[:random] if options
    rng = if rng && rng.respond_to?(:rand)
            SampleRandom.new rng
          else
            ::Kernel
          end

    return `self[#{rng.rand(`self.length`)}]` unless count

    %x{

      let abandon, spin, result, i, j, k, targetIndex, oldValue;

      if (count > self.length) {
        count = self.length;
      }

      switch (count) {
        case 0:
          return [];
          break;
        case 1:
          return [self[#{rng.rand(`self.length`)}]];
          break;
        case 2:
          i = #{rng.rand(`self.length`)};
          j = #{rng.rand(`self.length - 1`)};
          if (i <= j) {
            j++;
          }
          return [self[i], self[j]];
          break;
        default:
          if (self.length / count > 3) {
            abandon = false;
            spin = 0;

            result = #{ Array.new(count) };
            i = 1;

            result[0] = #{rng.rand(`self.length`)};
            while (i < count) {
              k = #{rng.rand(`self.length`)};
              j = 0;

              while (j < i) {
                while (k === result[j]) {
                  spin++;
                  if (spin > 100) {
                    abandon = true;
                    break;
                  }
                  k = #{rng.rand(`self.length`)};
                }
                if (abandon) { break; }

                j++;
              }

              if (abandon) { break; }

              result[i] = k;

              i++;
            }

            if (!abandon) {
              i = 0;
              while (i < count) {
                result[i] = self[result[i]];
                i++;
              }

              return result;
            }
          }

          result = self.slice(0);

          for (let c = 0; c < count; c++) {
            targetIndex = #{rng.rand(`self.length - c`)} + c;
            oldValue = result[c];
            result[c] = result[targetIndex];
            result[targetIndex] = oldValue;
          }

          return count === self.length ? result : #{`result`[0, count]};
      }
    }
  end

  def select(&block)
    return enum_for(:select) { size } unless block_given?

    %x{
      const result = [];

      for (let i = 0, item, value; i < self.length; i++) {
        item = self[i];

        value = $yield1(block, item);

        if ($truthy(value)) {
          result.push(item);
        }
      }

      return result;
    }
  end

  def select!(&block)
    return enum_for(:select!) { size } unless block_given?

    %x{
      $deny_frozen_access(self)

      const original = self.length;
      #{ keep_if(&block) };
      return self.length === original ? nil : self;
    }
  end

  def shift(count = undefined)
    `$deny_frozen_access(self)`

    if `count === undefined`
      return if `self.length === 0`
      return `shiftNoArg(self)`
    end

    count = `$coerce_to(count, Opal.Integer, 'to_int')`

    if `count < 0`
      ::Kernel.raise ::ArgumentError, 'negative array size'
    end

    return [] if `self.length === 0`

    `self.splice(0, count)`
  end

  def shuffle(rng = undefined)
    dup.to_a.shuffle!(rng)
  end

  def shuffle!(rng = undefined)
    %x{
      $deny_frozen_access(self);

      let randgen, i = self.length, j, tmp;

      if (rng !== undefined) {
        rng = $coerce_to_or_nil(rng, Opal.Hash, "to_hash");

        if (rng !== nil) {
          rng = #{rng[:random]};

          if (rng !== nil && #{rng.respond_to?(:rand)}) {
            randgen = rng;
          }
        }
      }

      while (i) {
        if (randgen) {
          j = randgen.$rand(i).$to_int();

          if (j < 0) {
            #{::Kernel.raise ::RangeError, "random number too small #{`j`}"}
          }

          if (j >= i) {
            #{::Kernel.raise ::RangeError, "random number too big #{`j`}"}
          }
        }
        else {
          j = #{rand(`i`)};
        }

        tmp = self[--i];
        self[i] = self[j];
        self[j] = tmp;
      }

      return self;
    }
  end

  def slice!(index, length = undefined)
    `$deny_frozen_access(self)`

    result = nil

    if `length === undefined`
      if ::Range === index
        range = index
        result = self[range]

        range_start = `range.begin === nil ? 0 : $coerce_to(range.begin, Opal.Integer, 'to_int')`
        range_end = `range.end === nil ? -1 : $coerce_to(range.end, Opal.Integer, 'to_int')`

        %x{
          if (range_start < 0) {
            range_start += self.length;
          }

          if (range_end < 0) {
            range_end += self.length;
          } else if (range_end >= self.length) {
            range_end = self.length - 1;
            if (range.excl) {
              range_end += 1;
            }
          }

          let range_length = range_end - range_start;
          if (range.excl && range.end !== nil) {
            range_end -= 1;
          } else {
            range_length += 1;
          }

          if (range_start < self.length && range_start >= 0 && range_end < self.length && range_end >= 0 && range_length > 0) {
            self.splice(range_start, range_length);
          }
        }
      else
        start = `$coerce_to(index, Opal.Integer, 'to_int')`
        %x{
          if (start < 0) {
            start += self.length;
          }

          if (start < 0 || start >= self.length) {
            return nil;
          }

          result = self[start];

          if (start === 0) {
            self.shift();
          } else {
            self.splice(start, 1);
          }
        }
      end
    else
      start = `$coerce_to(index, Opal.Integer, 'to_int')`
      length = `$coerce_to(length, Opal.Integer, 'to_int')`

      %x{
        if (length < 0) {
          return nil;
        }

        const end = start + length;

        result = #{self[start, length]};

        if (start < 0) {
          start += self.length;
        }

        if (start + length > self.length) {
          length = self.length - start;
        }

        if (start < self.length && start >= 0) {
          self.splice(start, length);
        }
      }
    end
    result
  end

  def sort(&block)
    return self unless `self.length > 1`

    %x{
      if (block === nil) {
        block = (a, b) => #{`a` <=> `b`};
      }

      return self.toSorted((x, y) => {
        let ret = block(x, y);

        if (ret === nil) {
          #{::Kernel.raise ::ArgumentError, "comparison of #{`x`.inspect} with #{`y`.inspect} failed"};
        }

        // <=> answers a plain number for the core classes, and only then are
        // the two tests worth doing without a dispatch each
        if (typeof ret === 'number') {
          return ret > 0 ? 1 : (ret < 0 ? -1 : 0);
        }

        return #{`ret` > 0} ? 1 : (#{`ret` < 0} ? -1 : 0);
      });
    }
  end

  def sort!(&block)
    %x{
      $deny_frozen_access(self)

      // Array#sort copies and sorts in one step (toSorted), so this copies
      // once; writing back keeps self untouched when the comparison fails.
      if (self.length > 1) {
        const result = #{`self`.sort(&block)};

        self.length = 0;
        fast_push(self, result);
      }

      return self;
    }
  end

  def sort_by!(&block)
    return enum_for(:sort_by!) { size } unless block_given?

    `$deny_frozen_access(self)`

    replace sort_by(&block)
  end

  def take(count)
    %x{
      if (count < 0) {
        #{::Kernel.raise ::ArgumentError};
      }

      return self.slice(0, count);
    }
  end

  def take_while(&block)
    %x{
      const result = [];

      for (let i = 0, item, value; i < self.length; i++) {
        item = self[i];

        value = block(item);

        if (value === false || value === nil) {
          return result;
        }

        result.push(item);
      }

      return result;
    }
  end

  def to_a
    %x{
      if (self.$$class === Opal.Array) {
        return self;
      }
      else {
        return Opal.Array.$new(self);
      }
    }
  end

  def to_ary
    self
  end

  def to_h(&block)
    array = self
    array = array.map(&block) if block_given?

    %x{
      let i, len = array.length, ary, key, val, hash = #{{}};

      for (i = 0; i < len; i++) {
        ary = $coerce_to_or_nil(array[i], Opal.Array, "to_ary");
        if (!ary.$$is_array) {
          #{::Kernel.raise ::TypeError, "wrong element type #{`array[i]`.class} at #{`i`} (expected array)"}
        }
        if (ary.length !== 2) {
          #{::Kernel.raise ::ArgumentError, "element has wrong array length at #{`i`} (expected 2, was #{`ary`.length})"}
        }
        key = ary[0];
        val = ary[1];
        $hash_put(hash, key, val);
      }

      return hash;
    }
  end

  def transpose
    %x{
      if (self.length === 0) return [];

      let result = [], max = nil, row, i, j;

      for (i = 0; i < self.length; i++) {
        row = convertToArray(self[i]);

        if (max === nil) {
          max = row.length;
        } else if (row.length !== max) {
          #{::Kernel.raise ::IndexError, "element size differs (#{`row.length`} should be #{`max`})"}
        }

        for (j = 0; j < max; j++) {
          (result[j] || (result[j] = [])).push(row[j]);
        }
      }

      return result;
    }
  end

  def union(*arrays)
    %x{
      // CRuby's small-array rule for union: the combined length of all
      // the arrays (self included) decides - up to the limit (16) the
      // answer comes from linear #eql? scans, #uniq's hash included.
      let total = self.length, ti;

      for (ti = 0; ti < arrays.length; ti++) {
        arrays[ti] = convertToArray(arrays[ti]);
        total += arrays[ti].length;
      }

      if (total <= 16) {
        let lin = [], li;

        for (li = 0; li < self.length; li++)
          if (!ary_eql_scan(lin, self[li])) lin.push(self[li]);

        for (ti = 0; ti < arrays.length; ti++)
          for (li = 0; li < arrays[ti].length; li++)
            if (!ary_eql_scan(lin, arrays[ti][li])) lin.push(arrays[ti][li]);

        return lin;
      }

      let result = self.$uniq();
      for (let i = 0; i < arrays.length; i++) result = result['$|'](arrays[i]);
      return result;
    }
  end

  def uniq(&block)
    %x{
      let hash = #{{}}, i, length, item, key;

      if (block === nil) {
        for (i = 0, length = self.length; i < length; i++) {
          item = self[i];
          if ($hash_get(hash, item) === undefined) {
            $hash_put(hash, item, item);
          }
        }
      }
      else {
        for (i = 0; i < self.length; i++) {
          item = self[i];
          key = $yield1(block, item);
          if ($hash_get(hash, key) === undefined) {
            $hash_put(hash, key, item);
          }
        }
      }

      return #{`hash`.values};
    }
  end

  def uniq!(&block)
    %x{
      $deny_frozen_access(self);

      let hash = #{{}}, i, item, key, delete_indexes = [];

      for (i = 0; i < self.length; i++) {
        item = self[i];
        key = (block === nil ? item : $yield1(block, item));

        if ($hash_get(hash, key) === undefined) {
          $hash_put(hash, key, item);
        } else {
          delete_indexes.push(i);
        }
      }

      for (i = delete_indexes.length - 1; i >= 0; i--) {
        self.splice(delete_indexes[i], 1);
      }

      return delete_indexes.length === 0 ? nil : self;
    }
  end

  def unshift(*objects)
    %x{
      $deny_frozen_access(self);

      const selfLength = self.length
      const objectsLength = objects.length
      if (objectsLength == 0) return self;
      const index = selfLength - objectsLength
      for (let i = 0; i < objectsLength; i++) {
        self.push(self[index + i])
      }
      let len = selfLength - 1
      while (len - objectsLength >= 0) {
        self[len] = self[len - objectsLength]
        len--
      }
      for (let j = 0; j < objectsLength; j++) {
        self[j] = objects[j]
      }
      return self;
    }
  end

  def values_at(*args)
    %x{
      let out = [], j, elem, i, start, finish, len = self.length;

      for (j = 0; j < args.length; j++) {
        elem = args[j];

        if (elem.$$is_range) {
          finish = elem.end   === nil ? -1 : $coerce_to(elem.end,   Opal.Integer, 'to_int');
          start  = elem.begin === nil ?  0 : $coerce_to(elem.begin, Opal.Integer, 'to_int');

          // A negative begin yields no values (matches the previous behaviour).
          if (start < 0) continue;

          if (finish < 0) finish += len;
          if (elem.excl && elem.end !== nil) finish--;
          if (finish < start) continue;

          for (i = start; i <= finish; i++) {
            out.push(i < len ? self[i] : nil);
          }
        } else {
          i = $coerce_to(elem, Opal.Integer, 'to_int');
          if (i < 0) i += len;
          out.push(i < 0 || i >= len ? nil : self[i]);
        }
      }

      return out;
    }
  end

  def zip(*others, &block)
    %x{
      let result = [], size = self.length, part, o, i, j, jj;

      for (j = 0, jj = others.length; j < jj; j++) {
        o = others[j];
        if (o.$$is_array) {
          continue;
        }
        if (o.$$is_range || o.$$is_enumerator) {
          others[j] = o.$take(size);
          continue;
        }
        let coerced = #{::Opal.coerce_to?(`o`, ::Array, :to_ary)};
        if (coerced === nil || coerced === undefined) {
          // CRuby names the type it cannot walk: to_ary failed and the
          // object does not respond to :each, so to_enum(:each) is out
          if (!(o['$respond_to?'] && o['$respond_to?']('each'))) {
            $raise(Opal.TypeError,
              'wrong argument type ' + #{`o`.class.name} + ' (must respond to :each)');
          }
          coerced = #{::Opal.coerce_to!(`o`, ::Enumerator, :to_enum, :each)};
        }
        others[j] = coerced.$to_a();
      }

      for (i = 0; i < size; i++) {
        part = [self[i]];

        for (j = 0, jj = others.length; j < jj; j++) {
          o = others[j][i] ?? nil;

          part[j + 1] = o;
        }

        result[i] = part;
      }

      if (block !== nil) {
        for (i = 0; i < size; i++) {
          Opal.yield1(block, result[i]);
        }

        return nil;
      }

      return result;
    }
  end

  def self.inherited(klass)
    %x{
      klass.$$prototype.$to_a = function() {
        return this.slice(0, this.length);
      }
    }
  end

  def instance_variables
    %x{
      const names = $send2(self, $find_super(self, 'instance_variables', self['$instance_variables'], false, true), 'instance_variables', [], nil);
      const result = [];
      for (let i = 0; i < names.length; i++) {
        const ivar = names[i];
        if (!/^@\d+$/.test(ivar) && ivar !== '@length') result.push(ivar);
      }
      return result;
    }
  end

  def pack(*args)
    ::Kernel.raise "To use Array#pack, you must first require 'corelib/array/pack'."
  end

  alias append push
  alias filter select
  alias filter! select!
  alias map collect
  alias map! collect!
  alias prepend unshift
  alias size length
  alias slice []
  alias to_s inspect

  ::Opal.pristine singleton_class, :allocate
  ::Opal.pristine self, :copy_instance_variables, :initialize_dup
end
