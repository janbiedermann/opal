# helpers: truthy, coerce_to, yield1, yieldX, deny_frozen_access, gvars
# backtick_javascript: true
# use_strict: true

class ::Enumerator
  class self::Lazy < self
    class self::StopLazyError < ::Exception; end

    %x{
      // CRuby's rb_enum_values_pack, applied at every Lazy stage's yield
      // boundary: zero yielded values become nil, one passes through,
      // several become an Array. (Enumerator#each itself keeps ordinary
      // block-arity semantics - ruby/spec's :enum_each family.)
      function lazy_pack_values(args) {
        if (args.length === 0) { return nil; }
        if (args.length === 1) { return args[0]; }
        return args.slice(0);
      }

      function lazy_pack_yield(yielder, args) {
        return yielder.$yield(lazy_pack_values(args));
      }

      // a stage that hands the yielded values to its block as they come
      // (map, take_while, drop_while) still sees a zero-value source yield
      // as one nil, the way CRuby's chain passes it on
      function lazy_raw_values(args) {
        return args.length === 0 ? [nil] : args;
      }

      // CRuby's grep path matches through the recording mechanism: the
      // match becomes $~ for this and for downstream blocks, a failed
      // match answers nil and records nil. Non-Regexp patterns go
      // through === as-is (never recording).
      function lazy_grep_match(pattern, param) {
        if (pattern.$$is_regexp) {
          var str = Opal.coerce_to_or_nil(param, Opal.String, "to_str");
          var m = (str === nil || str === undefined) ? null : pattern.exec(str);

          $gvars['~'] = m === null ? nil : #{::MatchData.new(`pattern`, `m`)};

          return m !== null;
        }

        return pattern['$==='](param);
      }

      // The buffered stages (chunk, chunk_while, slice_*) keep their state
      // in fields of the stage's own Lazy: $$reset_walk starts every walk
      // fresh (Lazy#initialize calls it before walking) and $$flush_w
      // releases the pending group, which Lazy#initialize runs only when
      // the source ends on its own - a walk stopped by take/first drops it,
      // as CRuby's does.
      // the walk's tail: a buffered stage releases its pending group when
      // the source ends on its own - a walk stopped by take or first has
      // already handed over the count it wanted and drops that group, as
      // CRuby's chain does
      function lazy_end_of_walk(stage, yielder, stopped) {
        if (!stopped && stage.$$flush_w) { stage.$$flush_w(yielder); }
      }

      function lazy_buffered(lazy, reset, flush) {
        lazy.$$reset_walk = reset;
        lazy.$$flush_w = flush;
        reset.call(lazy);
        return lazy;
      }

      // chunk: consecutive equal keys share a group; a nil key closes the
      // group (corelib/enumerable's Enumerable#chunk shape), and no block
      // means every value carries the key true
      function lazy_chunk_step(stage, yielder, entry, block) {
        var key = (block === nil || block === undefined) ? true : $yield1(block, entry),
            buf = stage.ck_buf,
            previous = stage.ck_key;

        if (key === nil) {
          if (buf.length) { yielder.$yield([previous, buf]); }
          stage.ck_buf = [];
          stage.ck_key = nil;
        } else if (previous === nil || previous === key) {
          buf.push(entry);
          stage.ck_key = key;
        } else {
          if (buf.length) { yielder.$yield([previous, buf]); }
          stage.ck_buf = [entry];
          stage.ck_key = key;
        }
      }

      function lazy_chunk_flush(stage, yielder) {
        if (stage.ck_buf.length) { yielder.$yield([stage.ck_key, stage.ck_buf]); }
      }

      // slice_when splits after a boundary the block answers, chunk_while
      // before a boundary it answers none of: one walk, two tests
      function lazy_split_step(stage, yielder, entry, block, invert) {
        if (stage.sp_have) {
          stage.sp_buf.push(stage.sp_prev);

          var boundary = $yieldX(block, [stage.sp_prev, entry]);

          if (invert ? !$truthy(boundary) : $truthy(boundary)) {
            yielder.$yield(stage.sp_buf);
            stage.sp_buf = [];
          }
        }

        stage.sp_prev = entry;
        stage.sp_have = true;
      }

      function lazy_split_flush(stage, yielder) {
        if (stage.sp_have) {
          stage.sp_buf.push(stage.sp_prev);
          stage.sp_have = false;
          yielder.$yield(stage.sp_buf);
        }
      }

      // slice_before closes a group before a matching element, slice_after
      // opens none until one matches (corelib/enumerable's pair again)
      function lazy_slice_before_step(stage, yielder, entry, block) {
        if ($truthy($yield1(block, entry)) && stage.sb_buf.length) {
          yielder.$yield(stage.sb_buf);
          stage.sb_buf = [];
        }

        stage.sb_buf.push(entry);
      }

      function lazy_slice_before_flush(stage, yielder) {
        if (stage.sb_buf.length) { yielder.$yield(stage.sb_buf); }
      }

      function lazy_slice_after_step(stage, yielder, entry, block) {
        if (stage.sa_buf === null) { stage.sa_buf = []; }

        if ($truthy($yield1(block, entry))) {
          stage.sa_buf.push(entry);
          yielder.$yield(stage.sa_buf);
          stage.sa_buf = null;
        } else {
          stage.sa_buf.push(entry);
        }
      }

      function lazy_slice_after_flush(stage, yielder) {
        if (stage.sa_buf !== null) { yielder.$yield(stage.sa_buf); }
      }

      // CRuby's lazy zip pulls each zipped object through an incremental
      // cursor; Opal's Enumerator#next materializes the walk (peek_values
      // collects every value), so an infinite cursor would never end.
      // Arrays and Integer-started Ranges get index cursors (the shapes
      // ruby/spec's infinite cases zip); other objects keep the
      // materialized Enumerator cursor, fine for bounded sources.
      function make_zip_cursor(obj) {
        if (obj.$$is_array) {
          let i = 0;
          return { next: function () { return i < obj.length ? obj[i++] : undefined; } };
        }

        if (obj.$$is_range) {
          let b = obj.begin, e = obj.end, excl = obj.excl;

          if (b !== nil && b.$$is_number && b % 1 === 0 &&
              (e === nil || e === Infinity || (e.$$is_number && e % 1 === 0))) {
            let i = 0;
            return {
              next: function () {
                let v = b + i;
                if (e !== nil && (excl ? v >= e : v > e)) { return undefined; }
                i++;
                return v;
              }
            };
          }
        }

        let en = Opal.send(obj, 'to_enum');
        return {
          next: function () {
            try {
              return en.$next();
            } catch (err) {
              if (err && err.$$class && Opal.is_a(err, Opal.StopIteration)) { return undefined; }
              throw err;
            }
          }
        };
      }
    }

    def self.for(object, *)
      lazy = super
      `lazy.enumerator = object`
      lazy
    end

    def initialize(object, size = nil, &block)
      `$deny_frozen_access(self)`

      unless block_given?
        ::Kernel.raise ::ArgumentError, 'tried to call lazy new without a block'
      end

      @enumerator = object

      super size do |yielder, *each_args|
        # Stage methods (drop/take/uniq/zip/chunk...) keep their per-walk
        # counters and buffers as fields on this Lazy; every walk runs this
        # generator body from the top, so resetting them here starts each
        # walk fresh.
        `if (#{self}.$$reset_walk) #{self}.$$reset_walk()`

        stopped = false

        begin
          object.each(*each_args) do |*elem|
            %x{
              elem.unshift(#{yielder});

              $yieldX(block, elem);
            }
          end
        rescue StopLazyError
          stopped = true
        end

        # a buffered stage releases its pending group only over a source
        # that ends on its own: after a StopLazyError stop (take, first)
        # CRuby's chain has already handed the count it wanted over
        `lazy_end_of_walk(self, #{yielder}, #{stopped})`
      end
    end

    def lazy
      self
    end

    def collect(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy map without a block'
      end

      Lazy.new(self, enumerator_size) do |yielder, *args|
        %x{
          // map takes the yielded values as they come (no packing), unlike
          // select/chunk/uniq below - ruby/spec's gathered-values family
          // pins the difference stage by stage
          var value = $yieldX(block, lazy_raw_values(args));

          #{yielder.yield `value`};
        }
      end
    end

    def collect_concat(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy map without a block'
      end

      Lazy.new(self, nil) do |yielder, *args|
        %x{
          var value = $yieldX(block, lazy_raw_values(args));

          if (#{`value`.respond_to? :force} && #{`value`.respond_to? :each}) {
            var lazy_yielder = #{yielder};
            Opal.send(value, 'each', [], function (v) {
              lazy_yielder.$yield(v);
              return nil;
            });
          }
          else {
            var array = #{::Opal.try_convert `value`, ::Array, :to_ary};

            if (array === nil) {
              lazy_pack_yield(#{yielder}, [value]);
            }
            else {
              var lazy_yielder2 = #{yielder};
              Opal.send(array, 'each', [], function (v) {
                lazy_yielder2.$yield(v);
                return nil;
              });
            }
          }
        }
      end
    end

    def drop(n)
      n = `$coerce_to(#{n}, #{::Integer}, 'to_int')`

      if n < 0
        ::Kernel.raise ::ArgumentError, 'attempt to drop negative size'
      end

      current_size = enumerator_size
      set_size     = if ::Integer === current_size
                       `current_size - n > 0 ? current_size - n : 0`
                     else
                       current_size
                     end

      # The counter is a per-walk field on the stage Lazy (the generator
      # block resets it when a new walk starts), so forcing twice answers
      # the same values.
      lazy = Lazy.new(self, set_size) do |yielder, *args|
        %x{
          if (lazy.dropped >= #{n}) {
            lazy_pack_yield(#{yielder}, args);
          } else {
            lazy.dropped++;
          }
        }
      end
      `lazy.$$reset_walk = function () { this.dropped = 0; }; lazy.dropped = 0`
      lazy
    end

    def drop_while(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy drop_while without a block'
      end

      lazy = Lazy.new(self, nil) do |yielder, *args|
        %x{
          // succeeded is a per-walk field too (see drop); the test sees the
          // yielded values as they come, like map's block
          if (!lazy.succeeded) {
            var value = $yieldX(block, lazy_raw_values(args));

            if (!$truthy(value)) {
              lazy.succeeded = true;

              lazy_pack_yield(#{yielder}, args);
            }
          } else {
            lazy_pack_yield(#{yielder}, args);
          }
        }
      end
      `lazy.$$reset_walk = function () { this.succeeded = false; }; lazy.succeeded = false`
      lazy
    end

    # The method to_enum wraps reaches the walk through this dispatcher: an
    # inherited Enumerable walk (each_slice, each_entry, cycle...) streams
    # its values through the block it is given and answers the receiver,
    # while one of this class's stage methods (with_index, select, map...)
    # only builds the stage. Walking that stage is what runs the block, and
    # the stage's own answers go nowhere - the shape CRuby's to_enum gives
    # a lazy chain.
    class self::Dispatcher
      def initialize(owner, method, args)
        @owner = owner
        @method = method
        @args = args
      end

      def each(&block)
        result = @owner.send(@method, *@args, &block)

        result.each { nil } if result.is_a?(::Enumerator::Lazy) && result != @owner

        result
      end

      # the chain reads like the enumerator it dispatches
      def inspect
        result = "#<Enumerator: #{@owner.inspect}:#{@method}"

        if @args.any?
          result += "(#{@args.inspect[::Range.new(1, -2)]})"
        end

        result + '>'
      end
    end

    # A Lazy's to_enum stays lazy: the inherited Enumerable methods build
    # their no-block enumerators through enum_for, so each_slice,
    # each_entry, cycle... answer Lazys over an infinite chain the same way
    # CRuby's do, with the caller's size block as the new size (a bare
    # to_enum has no size).
    def enum_for(method = :each, *args, &size)
      Lazy.new(Dispatcher.new(self, method, args), size) do |yielder, *values|
        yielder.yield(*values)
      end
    end

    # CRuby's eager: a plain Enumerator over the same chain, and building
    # it walks nothing
    def eager
      ::Enumerator.for(self, :each) { enumerator_size }
    end

    # Lazy#each answers the chain itself: ruby/spec's chunk name chains
    # .each { }.force, and the generator walk's own answer is an internal
    # object there
    def each(*args, &block)
      return super unless block

      super
      self
    end

    def filter_map(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy filter_map without a block'
      end

      Lazy.new(self, nil) do |yielder, *args|
        %x{
          var value = $yield1(block, lazy_pack_values(args));

          if (value !== nil && value !== undefined && value !== false) {
            #{yielder.yield `value`};
          }
        }
      end
    end

    def find_all(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy select without a block'
      end

      Lazy.new(self, nil) do |yielder, *args|
        %x{
          // the test sees one gathered value (ruby/spec's
          // gathered-values name), and so does the kept element
          var entry = lazy_pack_values(args);

          if ($truthy($yield1(block, entry))) {
            yielder.$yield(entry);
          }
        }
      end
    end

    def grep(pattern, &block)
      if block
        Lazy.new(self, nil) do |yielder, *args|
          %x{
            var param = lazy_pack_values(args);

            if ($truthy(lazy_grep_match(pattern, param))) {
              yielder.$yield($yield1(block, param));
            }
          }
        end
      else
        Lazy.new(self, nil) do |yielder, *args|
          %x{
            var param = lazy_pack_values(args);

            if ($truthy(lazy_grep_match(pattern, param))) {
              yielder.$yield(param);
            }
          }
        end
      end
    end

    def grep_v(pattern, &block)
      if block
        Lazy.new(self, nil) do |yielder, *args|
          %x{
            var param = lazy_pack_values(args);

            if (!$truthy(lazy_grep_match(pattern, param))) {
              yielder.$yield($yield1(block, param));
            }
          }
        end
      else
        Lazy.new(self, nil) do |yielder, *args|
          %x{
            var param = lazy_pack_values(args);

            if (!$truthy(lazy_grep_match(pattern, param))) {
              yielder.$yield(param);
            }
          }
        end
      end
    end

    def reject(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy reject without a block'
      end

      Lazy.new(self, nil) do |yielder, *args|
        %x{
          var entry = lazy_pack_values(args);

          if (!$truthy($yield1(block, entry))) {
            yielder.$yield(entry);
          }
        }
      end
    end

    def take(n)
      n = `$coerce_to(#{n}, #{::Integer}, 'to_int')`

      if n < 0
        ::Kernel.raise ::ArgumentError, 'attempt to take negative size'
      end

      current_size = enumerator_size
      set_size     = if ::Integer === current_size
                       n < current_size ? n : current_size
                     elsif current_size == ::Float::INFINITY
                       # CRuby's lazy_take_size: an endless source takes the
                       # count instead of staying endless
                       n
                     else
                       current_size
                     end

      if n == 0
        # the stage below still pulls one element before its count check,
        # but CRuby's take(0) never starts the source at all - an empty
        # walk stands in for it
        return Lazy.new(::Enumerator.for([], :each), set_size) do |yielder|
        end
      end

      lazy = Lazy.new(self, set_size) do |yielder, *args|
        %x{
          lazy.taken++;
          lazy_pack_yield(#{yielder}, args);

          // the stop comes after handing the last value over, so the source
          // is never resumed past it (ruby/spec's ScratchPad names)
          if (lazy.taken >= #{n}) { #{::Kernel.raise ::Enumerator::Lazy::StopLazyError} }
        }
      end
      `lazy.$$reset_walk = function () { this.taken = 0; }; lazy.taken = 0`
      lazy
    end

    def take_while(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'tried to call lazy take_while without a block'
      end

      Lazy.new(self, nil) do |yielder, *args|
        %x{
          var value = $yieldX(block, lazy_raw_values(args));

          if ($truthy(value)) {
            lazy_pack_yield(#{yielder}, args);
          }
          else {
            #{::Kernel.raise ::Enumerator::Lazy::StopLazyError};
          }
        }
      end
    end

    def chunk(&block)
      lazy = Lazy.new(self, nil) do |yielder, *args|
        `lazy_chunk_step(lazy, #{yielder}, lazy_pack_values(args), #{block})`
      end
      `lazy_buffered(lazy, function () { this.ck_buf = []; this.ck_key = nil; }, function (y) { lazy_chunk_flush(this, y); })`
    end

    def chunk_while(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'no block given'
      end

      lazy = Lazy.new(self, nil) do |yielder, *args|
        `lazy_split_step(lazy, #{yielder}, lazy_pack_values(args), #{block}, true)`
      end
      `lazy_buffered(lazy, function () { this.sp_buf = []; this.sp_have = false; this.sp_prev = nil; }, function (y) { lazy_split_flush(this, y); })`
    end

    def slice_when(&block)
      unless block
        ::Kernel.raise ::ArgumentError, 'wrong number of arguments (0 for 1)'
      end

      lazy = Lazy.new(self, nil) do |yielder, *args|
        `lazy_split_step(lazy, #{yielder}, lazy_pack_values(args), #{block}, false)`
      end
      `lazy_buffered(lazy, function () { this.sp_buf = []; this.sp_have = false; this.sp_prev = nil; }, function (y) { lazy_split_flush(this, y); })`
    end

    def slice_before(pattern = undefined, &block)
      if `pattern === undefined && block === nil`
        ::Kernel.raise ::ArgumentError, 'both pattern and block are given'
      end

      if `pattern !== undefined && block !== nil || arguments.length > 1`
        ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} expected 1)"
      end

      if `pattern !== undefined`
        block = ::Kernel.proc { |element| pattern === element }
      end

      lazy = Lazy.new(self, nil) do |yielder, *args|
        `lazy_slice_before_step(lazy, #{yielder}, lazy_pack_values(args), #{block})`
      end
      `lazy_buffered(lazy, function () { this.sb_buf = []; }, function (y) { lazy_slice_before_flush(this, y); })`
    end

    def slice_after(pattern = undefined, &block)
      if `pattern === undefined && block === nil`
        ::Kernel.raise ::ArgumentError, 'both pattern and block are given'
      end

      if `pattern !== undefined && block !== nil || arguments.length > 1`
        ::Kernel.raise ::ArgumentError, "wrong number of arguments (#{`arguments.length`} expected 1)"
      end

      if `pattern !== undefined`
        block = ::Kernel.proc { |element| pattern === element }
      end

      lazy = Lazy.new(self, nil) do |yielder, *args|
        `lazy_slice_after_step(lazy, #{yielder}, lazy_pack_values(args), #{block})`
      end
      `lazy_buffered(lazy, function () { this.sa_buf = null; }, function (y) { lazy_slice_after_flush(this, y); })`
    end

    def uniq(&block)
      lazy = Lazy.new(self, nil) do |yielder, *args|
        %x{
          var entry = lazy_pack_values(args),
              // an absent &block is Opal nil (JS-truthy), test it
              key = (block === nil || block === undefined) ? entry : $yield1(block, entry);

          // the seen-set is a Ruby Hash, not a JS Map: the gathered values
          // repeat as equal Arrays that a Map would keep apart
          if (Opal.hash_get(lazy.seen, key) === undefined) {
            Opal.hash_put(lazy.seen, key, entry);
            yielder.$yield(entry);
          }
        }
      end
      `lazy.$$reset_walk = function () { this.seen = Opal.hash_new(); }; lazy.seen = Opal.hash_new()`
      lazy
    end

    def compact
      Lazy.new(self, nil) do |yielder, *args|
        %x{
          var value = lazy_pack_values(args);

          if (value !== nil && value !== undefined) yielder.$yield(value);
        }
      end
    end

    def with_index(offset = 0, &block)
      # only a nil offset means "start at 0": false reaches CRuby's
      # TypeError from the to_int coercion
      offset = if offset.nil?
                 0
               else
                 `$coerce_to(#{offset}, Opal.Integer, 'to_int')`
               end

      lazy = nil
      lazy = Lazy.new(self, enumerator_size) do |yielder, *args|
        %x{
          // the block sees the packed source value and the index as two
          // arguments; the stage yields [packed, index] as its values
          if (block !== nil && block !== undefined) $yieldX(block, [lazy_pack_values(args), lazy.index]);

          lazy_pack_yield(#{yielder}, [lazy_pack_values(args), lazy.index]);
          lazy.index++;
        }
      end
      `lazy.$$reset_walk = function () { this.index = #{offset}; }; lazy.index = #{offset}`
      lazy
    end

    def zip(*args, &block)
      # CRuby checks the zipped objects at once (no implicit conversion of
      # Object into Enumerator); Opal's Object#each stub is a
      # NotImplementedError, so the TypeError comes from respond_to?. With
      # a block CRuby leaves the lazy chain: Enumerable#zip's eager walk
      # (yielding the pair lists to the block, answering self).
      args.each do |arg|
        unless `#{arg}['$respond_to?']('each')`
          ::Kernel.raise ::TypeError, "no implicit conversion of #{arg.class} into Enumerator"
        end
      end

      return super if block

      lazy = Lazy.new(self, enumerator_size) do |yielder, *elem|
        %x{
          // the stage block runs once per source element (elem are its
          // yielded values); advance each cursor - an exhausted one
          // answers nil - and yield the packed source value plus the
          // picked elements at the stage's boundary: [packed, zipped...]
          // (CRuby packs the source values first, then appends). Cursors
          // are made fresh per walk by $$reset_walk.
          var list = [], v;

          for (var i = 0; i < lazy.cursors.length; i++) {
            v = lazy.cursors[i].next();
            list.push(v === undefined ? nil : v);
          }

          lazy_pack_yield(yielder, [lazy_pack_values(elem)].concat(list));
        }
      end
      # one cursor per zipped object, rebuilt when a new walk
      # starts (Lazy#initialize calls $$reset_walk at the top of each);
      # this body is plain JS, naming the zip method's args local (a plain
      # JS Array) directly.
      `lazy.$$reset_walk = function () {
        var a = [];
        for (var i = 0; i < args.length; i++) {
          a.push(make_zip_cursor(args[i]));
        }
        this.cursors = a;
      }`
      lazy
    end

    # Opal's Enumerator#peek_values walks the whole source; a Lazy chain can
    # be endless, so pull just the prefix the cursor needs. The take()-stopped
    # walk evaluates exactly cursor+1 values and never resumes the source
    # past the last one, which is CRuby's peek pin (two peeks, one
    # evaluation; the next after a peek does not re-run the block).
    def peek_values
      %x{
        if (self.values === undefined || self.values === nil || self.cursor >= self.values.length) {
          var got = self.$take(self.cursor + 1).$force(),
              values = [];

          for (var i = 0; i < got.length; i++) {
            values.push(Array.isArray(got[i]) ? got[i] : [got[i]]);
          }

          self.values = values;
        }

        if (self.cursor >= self.values.length) {
          #{::Kernel.raise ::StopIteration, 'iteration reached an end'}
        }

        return self.values[self.cursor];
      }
    end

    # the peek cache is a walk of its own: rewinding drops it
    def rewind
      `self.values = nil`
      super
    end

    def inspect
      # Enumerator::Lazy.allocate answers the uninitialized form
      return "#<#{self.class}: uninitialized>" unless @enumerator

      "#<#{self.class}: #{@enumerator.inspect}>"
    end

    alias filter find_all
    alias flat_map collect_concat
    alias force to_a
    alias map collect
    alias select find_all
    alias to_enum enum_for
  end
end
