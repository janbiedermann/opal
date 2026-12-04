# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: apply_blockopts, jsid, raise, prepend_ary, get_ancestors

module ::Opal
  # Calls passed method on a ruby object with arguments and block:
  #
  # Can take a method or a method name.
  #
  # 1. When method name gets passed it invokes it by its name
  #    and calls 'method_missing' when object doesn't have this method.
  #    Used internally by Opal to invoke method that takes a block or a splat.
  # 2. When method (i.e. method body) gets passed, it doesn't trigger 'method_missing'
  #    because it doesn't know the name of the actual method.
  #    Used internally by Opal to invoke 'super'.
  #
  # @example
  #   var my_array = [1, 2, 3, 4]
  #   Opal.send(my_array, 'length')                    # => 4
  #   Opal.send(my_array, my_array.$length)            # => 4
  #
  #   Opal.send(my_array, 'reverse!')                  # => [4, 3, 2, 1]
  #   Opal.send(my_array, my_array['$reverse!']')      # => [4, 3, 2, 1]
  #
  # @param recv [Object] ruby object
  # @param method [Function, String] method body or name of the method
  # @param args [Array] arguments that will be passed to the method call
  # @param block [Function] ruby block
  # @param blockopts [Object, Number] optional properties to set on the block
  # @return [Object] returning value of the method call
  def self.send(recv, method, args, block, blockopts)
    %x{
      var body;

      if (typeof(method) === 'function') {
        body = method;
        method = null;
      } else if (typeof(method) === 'string') {
        body = recv[$jsid(method)];
      } else {
        $raise(Opal.NameError, "Passed method should be a string or a function");
      }

      if (block != null && body != null && body.$$ub)
        Opal.unused_block_warning(body, blockopts);

      return Opal.send2(recv, body, method, args, block, blockopts);
    }
  end

  # CRuby's :strict_unused_block warning: a call that passes a block to a
  # definition that cannot use it. The marker (body.$$ub = [name, def file,
  # def line]) and the call-site stamp (blockopts.$$cl = [file, line]) only
  # exist in -A-compiled code; the gate is the category tri-state through
  # Opal.unused_block_warn_p, and only the first call to one definition
  # body warns. Singleton methods of objects are named bare, class-level
  # entries get the owner prefix (K#m instance / K.m singleton-of-class).
  # Returns the message when the warning fires, nil otherwise.
  def self.unused_block_warning(body, blockopts)
    return nil unless `Opal.unused_block_warn_p && Opal.unused_block_warn_p()`

    # Single-line expression x-string (runtime-mode files have no $dstr and
    # a multiline %x{} cannot be an assignment RHS).
    msg = `(() => { if (body.$$ub_warned) return null; var ub_cl = (blockopts != null && typeof blockopts === "object") ? blockopts.$$cl : undefined; if (ub_cl === undefined) return null; body.$$ub_warned = true; var ub_name = body.$$ub[0], ub_file = body.$$ub[1], ub_line = body.$$ub[2]; var owner = body.$$owner, label; if (owner != null && owner.$$is_singleton) { var att = owner.$$attached; label = (att != null && (att.$$is_class || att.$$is_module)) ? att.$name() + "." + ub_name : ub_name; } else if (owner != null && (owner.$$is_class || owner.$$is_module)) { label = owner.$name() + "#" + ub_name; } else label = ub_name; return ub_cl[0] + ":" + ub_cl[1] + ": warning: the block passed to '" + label + "' defined at " + ub_file + ":" + ub_line + " may be ignored"; })()`
    return nil if `msg === null`

    ::Kernel.warn msg
    msg
  end

  def self.send2(recv, body, method, args, block, blockopts)
    %x{
      if (body == null && method != null && recv.$method_missing) {
        body = recv.$method_missing;
        args = $prepend_ary(method, args);
      }

      $apply_blockopts(block, blockopts);

      if (typeof block === 'function') body.$$p = block;
      return body.apply(recv, args);
    }
  end

  def self.refined_send(refinement_groups, recv, method, args, block, blockopts)
    %x{
      var i, j, k, ancestors, ancestor, refinements, refinement, refine_modules, refine_module, body;

      ancestors = $get_ancestors(recv);

      // For all ancestors that there are, starting from the closest to the furthest...
      for (i = 0; i < ancestors.length; i++) {
        ancestor = Opal.id(ancestors[i]);

        // For all refinement groups there are, starting from the closest scope to the furthest...
        for (j = 0; j < refinement_groups.length; j++) {
          refinements = refinement_groups[j];

          // For all refinements there are, starting from the last `using` call to the furthest...
          for (k = refinements.length - 1; k >= 0; k--) {
            refinement = refinements[k];
            if (refinement.$$refine_modules === undefined) continue;

            // A single module being given as an argument of the `using` call contains multiple
            // refinement modules
            refine_modules = refinement.$$refine_modules;

            // Does this module refine a given call for a given ancestor module?
            if (refine_modules[ancestor] === undefined) continue;
            refine_module = refine_modules[ancestor];

            // Does this module define a method we want to call?
            if (refine_module.$$prototype[$jsid(method)] !== undefined) {
              body = refine_module.$$prototype[$jsid(method)];
              return Opal.send2(recv, body, method, args, block, blockopts);
            }
          }
        }
      }

      return Opal.send(recv, method, args, block, blockopts);
    }
  end

  # Ruby 4.1 Proc#refined: while a refined proc runs, its refinement modules
  # ride this stack (the Proc#refined wrapper pushes/pops one group per call).
  # Opal's refinement dispatch is otherwise compile-time (refined_send at the
  # call sites of a `using` file), so a refined proc's ordinary call sites only
  # reach the refinements through the method-missing path: a name the receiver
  # lacks looks its body up here before NoMethodError. Refinements overriding
  # an EXISTING slot stay out of reach (the call never consults them) - the
  # documented model gap of runtime refinement activation.
  `Opal.refinement_stack = []`

  # The same ancestor/group walk as refined_send, lookup only: the innermost
  # refined proc's group first, and within a group the last given module
  # first (the applied-last precedence the Proc#refined specs pin).
  def self.refinement_lookup(recv, method)
    %x{
      var stack = Opal.refinement_stack,
          i, j, k, ancestors, ancestor, refinements, refinement,
          refine_modules, refine_module, body;

      if (stack.length === 0) return undefined;

      ancestors = $get_ancestors(recv);

      for (i = 0; i < ancestors.length; i++) {
        ancestor = Opal.id(ancestors[i]);

        for (j = stack.length - 1; j >= 0; j--) {
          refinements = stack[j];

          for (k = refinements.length - 1; k >= 0; k--) {
            refinement = refinements[k];
            if (refinement.$$refine_modules === undefined) continue;

            refine_modules = refinement.$$refine_modules;
            if (refine_modules[ancestor] === undefined) continue;
            refine_module = refine_modules[ancestor];

            body = refine_module.$$prototype[$jsid(method)];
            if (body !== undefined) return body;
          }
        }
      }

      return undefined;
    }
  end
end

::Opal
