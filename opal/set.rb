# helpers: freeze, deny_frozen_access, send, truthy, yield1, hash_get, hash_delete, thrower, eqeq
# backtick_javascript: true
# use_strict: true

# Portions Copyright (c) 2002-2013 Akinori MUSHA <knu@iDaemons.org>

# Set#divide's arity-2 form runs the strongly connected components of the
# relation graph (Graph below); tsort is pure Ruby and pulls in nothing else
require 'tsort'

class ::Set
  include ::Enumerable

  def self.[](*ary)
    new(ary)
  end

  def initialize(enum = nil, &block)
    @hash = {}

    return if enum.nil?

    if block
      do_with_enum(enum) { |item| add(yield(item)) }
    else
      merge(enum)
    end
  end

  # the duck-typed Enumerable read-in: each_entry when the object has one,
  # else each (CRuby's Set calls neither Enumerable#none nor is_a?)
  def do_with_enum(enumerable, &block)
    if enumerable.respond_to?(:each_entry)
      enumerable.each_entry(&block) if block
    elsif enumerable.respond_to?(:each)
      enumerable.each(&block) if block
    else
      ::Kernel.raise ::ArgumentError, 'value must be enumerable'
    end
  end
  private :do_with_enum

  # Set#divide's TSort graph: an element's array of the elements it relates
  # to; the strongly connected components are the divided subsets
  class Graph
    include ::TSort

    def initialize
      @edges = {}
    end

    def []=(node, children)
      @edges[node] = children
    end

    def tsort_each_node(&block)
      @edges.each_key(&block)
    end

    def tsort_each_child(node, &block)
      @edges.fetch(node).each(&block)
    end
  end

  # clone copies the instance variables, and a frozen Set's Hash is frozen:
  # the copy takes its own (unfrozen) Hash, as CRuby's initialize_copy does;
  # Set#freeze still freezes both sides afterwards
  def initialize_copy(other)
    @hash = other.instance_variable_get(:@hash).dup
  end

  def dup
    result = self.class.new
    # the flag belongs to the hash, not the elements: copy it before merging
    result.compare_by_identity if compare_by_identity?
    result.merge(self)
  end

  def -(enum)
    unless enum.respond_to? :each
      ::Kernel.raise ::ArgumentError, 'value must be enumerable'
    end

    dup.subtract(enum)
  end

  # Ruby 4.0 renders a Set as `Set[elem, elem]` (inspect and to_s are one
  # method); an element already being rendered - a cycle - prints `Set[...]`.
  def to_s
    `(() => $set_to_s(self, []))()`
  end

  def ==(other)
    %x{
      if (self === other) {
        return true;
      }

      // other.instance_of?(self.class), and its own @hash instead of
      // instance_variable_get(:@hash)
      if ($truthy(other['$instance_of?'](self.$$class))) {
        return $eqeq(self.hash, other.hash);
      }

      // is_a? goes through the method: a Set-like object may fake it
      if ($truthy(other['$is_a?'](#{::Set})) && self.hash.size === other.$size()) {
        // other.all? { |o| @hash.include?(o) }, with Hash#include? inlined
        let $return = $thrower('return');

        try {
          $send(other, 'each', [], function $$set_eq(o) {
            if ($hash_get(self.hash, o) === undefined) {
              $return.$throw(false, false);
            }
          });
        } catch ($e) {
          if ($e === $return) return $e.$v;
          throw $e;
        } finally {
          $return.is_orphan = true;
        }

        return true;
      }

      return false;
    }
  end

  def add(o)
    # left in Ruby: `@hash[o] = true` already compiles to one Hash call, and
    # the JS body with $deny_frozen_access + $hash_put measured slower (97 -> 105 ns)
    `check_iterating(self)`
    @hash[o] = true
    self
  end

  def classify(&block)
    return enum_for(:classify) unless block_given?

    # Ruby 4.1: the bucket Sets carry self's compare_by_identity flag
    carry = compare_by_identity?
    result = ::Hash.new do |h, k|
      bucket = self.class.new
      bucket.compare_by_identity if carry
      # the default proc must store the bucket: #[] reads it back per key
      h[k] = bucket
    end

    # left in Ruby: the JS body measured the same (1552 -> 1555 ns), the cost is
    # the default-proc Hash#[] and Set#add
    each { |item| result[yield(item)].add item }

    result
  end

  def collect!(&block)
    return enum_for(:collect!) unless block_given?
    # Ruby 4.1 keeps the compare_by_identity flag across the rebuild: #replace
    # takes the flag from its Set argument, so the fresh Set must carry it
    carry = compare_by_identity?
    # left in Ruby: the JS body measured the same (1839 -> 1882 ns)
    result = self.class.new
    result.compare_by_identity if carry
    each { |item| result << yield(item) }
    replace result
  end

  def compare_by_identity
    raise ::FrozenError, "can't modify frozen #{self.class.name}: #{to_s}" if frozen?

    if @hash.respond_to?(:compare_by_identity)
      @hash.compare_by_identity
      self
    else
      raise NotImplementedError, "#{self.class.name}\##{__method__} is not implemented"
    end
  end

  def compare_by_identity?
    @hash.respond_to?(:compare_by_identity?) && @hash.compare_by_identity?
  end

  def delete(o)
    @hash.delete(o)
    self
  end

  def delete?(o)
    if include?(o)
      delete(o)
      self
    end
  end

  def delete_if(&block)
    return enum_for(:delete_if) unless block_given?
    # @hash.delete_if should be faster, but using it breaks the order
    # of enumeration in subclasses.
    %x{
      let doomed = [];

      $send(self, 'each', [], function $$delete_if(o) {
        if ($truthy($yield1(block, o))) {
          doomed.push(o);
        }
      });

      delete_keys(self, doomed);

      return self;
    }
  end

  def freeze
    return self if frozen?

    @hash.freeze
    `$freeze(self)`
  end

  def keep_if(&block)
    return enum_for(:keep_if) unless block_given?
    %x{
      let doomed = [];

      $send(self, 'each', [], function $$keep_if(o) {
        if (!$truthy($yield1(block, o))) {
          doomed.push(o);
        }
      });

      delete_keys(self, doomed);

      return self;
    }
  end

  def reject!(&block)
    return enum_for(:reject!) unless block_given?
    before = size
    delete_if(&block)
    size == before ? nil : self
  end

  def select!(&block)
    return enum_for(:select!) unless block_given?
    before = size
    keep_if(&block)
    size == before ? nil : self
  end

  def add?(o)
    if include?(o)
      nil
    else
      add(o)
    end
  end

  def each(&block)
    return enum_for(:each) unless block_given?
    `self.$$iterating = (self.$$iterating || 0) + 1`
    begin
      @hash.each_key(&block)
    ensure
      `self.$$iterating--`
    end
    self
  end

  def empty?
    `self.hash.size === 0`
  end

  def clear
    @hash.clear
    self
  end

  def include?(o)
    # Hash#include? is `$hash_get(self, key) !== undefined`
    `$hash_get(self.hash, o) !== undefined`
  end

  # the parameter is named `enumerable`, not `enum`: `enum` is a JavaScript
  # reserved word, so a %x{} body cannot reference it
  def merge(*args)
    args.each do |enumerable|
      if enumerable.instance_of?(self.class)
        # the fast path bypasses #add: it checks the iteration itself, and
        # Hash#update keeps this set's compare_by_identity flag
        `check_iterating(self)`
        @hash.update(enumerable.instance_variable_get(:@hash))
      else
        do_with_enum(enumerable) { |item| add(item) }
      end
    end

    self
  end

  def replace(enum)
    `check_iterating(self)`

    if ::Set === enum
      # a Set argument decides the mode: its compare_by_identity flag is
      # transferred, in both directions
      new_hash = {}
      new_hash.compare_by_identity if enum.compare_by_identity?
      @hash = new_hash
      merge(enum)
    else
      clear
      merge(enum)
    end

    self
  end

  def size
    # Hash#size is an alias of #length, whose body is `self.size`
    `self.hash.size`
  end

  # content-based like CRuby's: Hash#hash ignores the insertion order and
  # keeps the cyclic-structure guard; this is what makes equal nested Sets
  # work as Hash keys and lets Set#== compare the @hashes directly
  def hash
    @hash.hash
  end

  # `enumerable`, not `enum`: `enum` is a JavaScript reserved word
  def subtract(enumerable)
    %x{
      $send(enumerable, 'each', [], function $$subtract(item) {
        $deny_frozen_access(self.hash);
        $hash_delete(self.hash, item);
      });

      return self;
    }
  end

  def |(enum)
    unless enum.respond_to? :each
      ::Kernel.raise ::ArgumentError, 'value must be enumerable'
    end
    dup.merge(enum)
  end

  def &(enum)
    unless enum.respond_to? :each
      ::Kernel.raise ::ArgumentError, 'value must be enumerable'
    end
    dup.keep_if { |o| enum.include?(o) }
  end

  # symmetric difference: an element given twice is removed from self once,
  # and an element not in self is added once (the hash dedups the additions)
  def ^(enum)
    unless enum.respond_to? :each
      ::Kernel.raise ::ArgumentError, 'value must be enumerable'
    end

    result = dup
    enum.each do |item|
      if include?(item)
        result.delete(item)
      else
        result.add(item)
      end
    end
    result
  end

  def flatten
    # Ruby 4.1: the answer carries self's compare_by_identity flag
    result = self.class.new
    result.compare_by_identity if compare_by_identity?
    result.flatten_merge(self)
  end

  def flatten!
    # self is only touched when there is a Set to dissolve: a Set that holds
    # no Set keeps everything, including the compare_by_identity flag
    has_nested = false
    each { |o| has_nested = true if ::Set === o }
    return nil unless has_nested

    result = self.class.new
    result.compare_by_identity if compare_by_identity?
    result.flatten_merge(self)
    replace(result)
  end

  def flatten_merge(set, seen = Set.new)
    set.each do |o|
      if ::Set === o
        if seen.include?(o)
          ::Kernel.raise ::ArgumentError, 'tried to flatten recursive Set'
        end
        seen.add(o)
        flatten_merge(o, seen)
        seen.delete(o)
      else
        add(o)
      end
    end
    self
  end

  %x{
    function is_set(set) {
      #{`set`.is_a?(::Set) || ::Kernel.raise(::ArgumentError, 'value must be a set')}
    }

    // the flag a `each` holds while it walks; add/merge/replace refuse to
    // move the hash under the walk, as CRuby's does
    function check_iterating(set) {
      if (set.$$iterating > 0) {
        Opal.Kernel.$raise(Opal.RuntimeError, "can't add a new item into set during iteration");
      }
    }

    // Ruby 4.0's Set rendering: `Set[a, b]`, and `Set[...]` for an element
    // already on the stack - CRuby's cycle marker
    function $set_to_s(set, stack) {
      if (stack.indexOf(set) !== -1) return 'Set[...]';

      stack.push(set);
      try {
        var keys = set.hash.$keys(),
            parts = new Array(keys.length);
        for (var i = 0; i < keys.length; i++) {
          var key = keys[i];
          parts[i] = Opal.is_a(key, Opal.Set) ? $set_to_s(key, stack) : Opal.$inspect(key);
        }
        return 'Set[' + parts.join(', ') + ']';
      } finally {
        stack.pop();
      }
    }

    // the keys `delete_if` and `keep_if` decided to drop
    function delete_keys(set, keys) {
      for (let i = 0, length = keys.length; i < length; i++) {
        $hash_delete(set.hash, keys[i]);
      }
    }

    // every element of `from` is in the Set `into`; the thrower stops the
    // walk at the first miss, like the `all?` these methods used to call
    function all_included(from, into) {
      let $return = $thrower('return');

      try {
        $send(from, 'each', [], function $$all_included(o) {
          if (!$truthy(into['$include?'](o))) {
            $return.$throw(false, false);
          }
        });
      } catch ($e) {
        if ($e === $return) return $e.$v;
        throw $e;
      } finally {
        $return.is_orphan = true;
      }

      return true;
    }
  }

  def superset?(set)
    `is_set(set)`
    `self.hash.size < set.$size() ? false : all_included(set, self)`
  end

  def proper_superset?(set)
    `is_set(set)`
    `self.hash.size <= set.$size() ? false : all_included(set, self)`
  end

  def subset?(set)
    `is_set(set)`
    `set.$size() < self.hash.size ? false : all_included(self, set)`
  end

  def proper_subset?(set)
    `is_set(set)`
    `set.$size() <= self.hash.size ? false : all_included(self, set)`
  end

  # 0 for equal sets, -1/+1 for a proper subset/superset, nil otherwise
  def <=>(set)
    return nil unless set.is_a?(::Set)

    case size <=> set.size
    when -1 then -1 if proper_subset?(set)
    when +1 then +1 if proper_superset?(set)
    else 0 if self == set
    end
  end

  def intersect?(set)
    `is_set(set)`
    # left in Ruby: both branches stop at the first hit, so the thrower a JS
    # body needs costs more than Enumerable#any? saves (2919 -> 3313 ns)
    if size < set.size
      any? { |o| set.include?(o) }
    else
      set.any? { |o| include?(o) }
    end
  end

  def disjoint?(set)
    !intersect?(set)
  end

  def to_a
    @hash.keys
  end

  # split by the block's return values: one subset per distinct value
  # (arity <= -1 or > 2 blocks still get one element per call), or the
  # connected components of an arity-2 relation, via Graph's TSort walk;
  # 4.0 does not call the block on an element paired with itself
  def divide(&func)
    return enum_for(:divide) { size } unless func

    if func.arity == 2
      graph = Graph.new
      each do |u|
        graph[u] = edges = []
        each { |v| edges << v if u != v && func.call(u, v) }
      end

      carry = compare_by_identity?
      divided = Set.new
      graph.each_strongly_connected_component do |component|
        part = self.class.new(component)
        part.compare_by_identity if carry
        divided.add(part)
      end
      divided
    else
      Set.new(classify(&func).values)
    end
  end

  def join(separator = nil)
    to_a.join(separator)
  end

  def pretty_print_cycle(pp)
    pp.text('Set[...]')
  end

  alias + |
  alias === include?
  alias < proper_subset?
  alias << add
  alias <= subset?
  alias > proper_superset?
  alias >= superset?
  alias difference -
  alias eql? ==
  alias filter! select!
  alias inspect to_s
  alias intersection &
  alias length size
  alias map! collect!
  alias member? include?
  alias union |
end
