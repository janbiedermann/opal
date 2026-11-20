# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: apply_blockopts, raise

module ::Opal
  %x{
    function call_lambda(block, arg, ret) {
      try {
        block(arg);
      } catch (e) {
        if (e === ret) {
          return ret.$v;
        }
        throw e;
      }
    }

    // The paths of Opal.yield1 for the blocks that expand the yielded value
    // into their parameters, or that catch a return. Keeping them out of yield1
    // keeps it small enough for its callers to inline the fast path.
    function yield1_expanding(block, arg) {
      var has_mlhs = block.$$has_top_level_mlhs_arg,
          has_trailing_comma = block.$$has_trailing_comma_in_args,
          is_returning_lambda = block.$$is_lambda && block.$$ret;

      // Keyword parameters do not count toward the positional arity that
      // decides the expansion (see the $$expand_pos blockopt): the JS
      // formal count includes the kwargs slot and the deferred-arg dummies.
      var plen = block.$$expand_pos === undefined ? block.length : block.$$expand_pos;

      if (plen > 1 || ((has_mlhs || has_trailing_comma) && plen === 1)) {
        arg = Opal.to_ary(arg);
      }

      if ((plen > 1 || (has_trailing_comma && plen === 1)) && arg.$$is_array) {
        if (is_returning_lambda) {
          return call_lambda(block.apply.bind(block, null), arg, block.$$ret);
        }
        return block.apply(null, arg);
      }
      else {
        if (is_returning_lambda) {
          return call_lambda(block, arg, block.$$ret);
        }
        return block(arg);
      }
    }
  }

  def self.lambda(block, blockopts)
    %x{
      block.$$is_lambda = true;
      block.$$p = nil;

      $apply_blockopts(block, blockopts);

      return block;
    }
  end

  # The &obj block-pass conversion (the compiler emits this helper for it,
  # passing the receiver and the result of its to_proc send - which keeps
  # the compiler's normal dispatch so refinements reach it): CRuby takes
  # the conversion when it produces a Proc, and raises "no implicit
  # conversion of X into Proc" when the object has no to_proc and "can't
  # convert X into Proc (X#to_proc gives Y)" when it answers something
  # else. nil passes through: `f(&nil)` means no block.
  def self.to_proc_check(value, converted)
    %x{
      if (converted == null || converted === nil) return nil;
      if (typeof converted === "function" || converted.$$is_proc || converted.$$is_lambda) return converted;
      var cls = function (obj) {
        // Opal has no Integer/Float class names to print (both are the
        // bridged Number), so those answer their own names by shape.
        if (obj.$$is_number) return Number.isInteger(obj) ? "Integer" : "Float";
        return String(obj.$$class.$to_s());
      };
      // Opal's Kernel#to_proc answers self - a conversion that just returns
      // the receiver is CRuby's "the object has no to_proc at all".
      if (converted === value) {
        Opal.$raise(Opal.TypeError, "no implicit conversion of " + cls(value) + " into Proc");
      }
      Opal.$raise(Opal.TypeError, "can't convert " + cls(value) + " into Proc (" +
        cls(value) + "#to_proc gives " + cls(converted) + ")");
    }
  end

  # The lambda(&obj) conversion shape (the compiler emits this helper for
  # that syntax alone - a literal block keeps the Kernel#lambda method
  # path). CRuby 3.x+ answers the very proc when the conversion lands on a
  # lambda, takes the to_proc conversion when it produces one, and raises
  # the literal-block ArgumentError for everything else.
  def self.lambda_amp(block = nil)
    %x{
      // Opal.$raise, not the $raise helper: in a runtime-mode file the
      // helper binding reads Opal.raise at file-boot, which can be
      // undefined; the ::Opal.raise method slot (Opal.$raise) is live.
      if (block == null || block === nil) {
        Opal.$raise(Opal.ArgumentError, 'tried to create Proc object without a block');
      }
      if (!block.$$is_proc && !block.$$is_lambda) {
        // primitives carry $$stub functions for methods they lack, so the
        // duck test must reject those; and Opal's Enumerable#to_proc (which
        // Numeric reaches through IO) answers self, so a conversion that
        // doesn't produce a callable is no conversion at all
        var orig = block, $tp = block['$to_proc'];
        if ($tp && !$tp.$$stub) block = block.$to_proc();
        if (!block.$$is_proc && !block.$$is_lambda) {
          // CRuby names the receiver's class. Opal has no Numeric class
          // name to print for Integer/Float (both are Number), so that
          // shape can only answer the spec's own Number wording; other
          // receivers name their own class.
          var cls = String(orig.$$class.$to_s());
          if (orig.$$is_number) cls = 'Number';
          Opal.$raise(Opal.TypeError, 'no implicit conversion of ' + cls + ' into Proc');
        }
      }
      if (block.$$is_lambda) return block;
      Opal.$raise(Opal.ArgumentError, 'the lambda method requires a literal block');
    }
  end

  # Arity count error dispatcher for blocks
  #
  # @param actual [Fixnum] number of arguments given to block
  # @param expected [Fixnum] expected number of arguments
  # @param context [Object] context of the block definition
  # @raise [ArgumentError]
  def self.block_ac(actual, expected, context)
    %x{
      $raise(Opal.ArgumentError, 'wrong number of arguments (given ' + actual + ', expected ' + expected + ')')
    }
  end

  # handles yield calls for 1 yielded arg
  def self.yield1(block, arg)
    %x{
      if (typeof(block) !== "function") {
        $raise(Opal.LocalJumpError, "no block given");
      }

      // A block that takes a single argument and needs no array expansion is
      // called directly. Every function inherits $$direct = true, and the
      // compiler marks the blocks that do not with $$direct = false.
      if (block.length < 2 && block.$$direct === true) {
        return block(arg);
      }

      return yield1_expanding(block, arg);
    }
  end

  # handles yield for > 1 yielded arg
  def self.yieldX(block, args)
    %x{
      if (typeof(block) !== "function") {
        $raise(Opal.LocalJumpError, "no block given");
      }

      // Keyword parameters do not count toward the positional expansion
      // arity (see the $$expand_pos blockopt).
      var plen = block.$$expand_pos === undefined ? block.length : block.$$expand_pos;

      if (plen > 1 && args.length === 1) {
        if (args[0].$$is_array) {
          args = args[0];
        }
      }

      if (block.$$is_lambda && block.$$ret) {
        return call_lambda(block.apply.bind(block, null), args, block.$$ret);
      }
      return block.apply(null, args);
    }
  end
  `Opal.prop(Function.prototype, '$$direct', true)`
end

::Opal
