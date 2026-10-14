# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true
# helpers: truthy, deny_frozen_access

# rubocop:disable Layout/EmptyLineBetweenDefs

module ::Opal
  # Operator helpers
  # ----------------

  %x{
    // CRuby invalidates its numeric inline caches when an operator method
    // is overridden (Integer.prepend(M), a Numeric#+ redefinition, ...).
    // The JS fast path stays allowed only while the method the prototype
    // chain answers is still the boot one; any override changes the
    // function the lookup finds, and the call falls through to it. The
    // pristine function is recorded on the first numeric call - boot runs
    // numeric operators before any user code can override them.
    var $pristine_ops = {};
    function num_fast(l, r, jsid, op) {
      if (typeof l === 'number' && typeof r === 'number') {
        var fn = l[jsid];
        if (fn !== $pristine_ops[jsid] &&
            !($pristine_ops[jsid] === undefined && typeof fn === 'function' &&
              ($pristine_ops[jsid] = fn))) {
          return fn === undefined ? l[jsid](r) : fn.call(l, r);
        }
        switch (op) {
          case 0: return l + r;
          case 1: return l - r;
          case 2: return l * r;
          // case 3 stays the raw JS /: CRuby's Integer#/ floors, but a
          // whole-valued Float is the same Double, so the fast path follows
          // Float#/ (the Integer#/ answers sit in the whole-valued filter
          // family) - and idioms like 1.0/3 must keep answering 0.3333.
          case 3: return l / r;
          case 4: return l < r;
          case 5: return l > r;
          case 6: return l <= r;
          default: return l >= r;
        }
      }
      return l[jsid](r);
    }
  }

  def self.rb_plus(l, r) =
    `num_fast(l, r, '$+', 0)`
  def self.rb_minus(l, r) =
    `num_fast(l, r, '$-', 1)`
  def self.rb_times(l, r) =
    `num_fast(l, r, '$*', 2)`
  def self.rb_divide(l, r) =
    `num_fast(l, r, '$/', 3)`
  def self.rb_lt(l, r) =
    `num_fast(l, r, '$<', 4)`
  def self.rb_gt(l, r) =
    `num_fast(l, r, '$>', 5)`
  def self.rb_le(l, r) =
    `num_fast(l, r, '$<=', 6)`
  def self.rb_ge(l, r) =
    `num_fast(l, r, '$>=', 7)`

  # Optimized helpers for calls like $truthy((a)['$==='](b)) -> $eqeqeq(a, b)
  %x{
    function are_both_numbers_or_strings(lhs, rhs) {
      return (typeof lhs === 'number' && typeof rhs === 'number') ||
             (typeof lhs === 'string' && typeof rhs === 'string');
    }
  }

  def self.eqeq(lhs, rhs) =
    `are_both_numbers_or_strings(lhs,rhs) ? lhs === rhs : $truthy((lhs)['$=='](rhs))`
  def self.eqeqeq(lhs, rhs) =
    `are_both_numbers_or_strings(lhs,rhs) ? lhs === rhs : $truthy((lhs)['$==='](rhs))`
  def self.neqeq(lhs, rhs) =
    `are_both_numbers_or_strings(lhs,rhs) ? lhs !== rhs : $truthy((lhs)['$!='](rhs))`

  def self.not(arg)
    %x{
      if (undefined === arg || null === arg || false === arg || nil === arg) return true;
      if (true === arg || arg['$!'].$$pristine) return false;
      return $truthy(arg['$!']());
    }
  end

  # Shortcuts - optimized function generators for simple kinds of functions

  def self.return_self = `this`

  def self.return_ivar(ivar)
    %x{
      return function() {
        if (this[ivar] == null) { return nil; }
        return this[ivar];
      }
    }
  end

  def self.assign_ivar(ivar)
    %x{
      return function(val) {
        $deny_frozen_access(this);
        return this[ivar] = val;
      }
    }
  end

  def self.assign_ivar_val(ivar, static_val)
    %x{
      return function() {
        $deny_frozen_access(this);
        return this[ivar] = static_val;
      }
    }
  end

  # Arrays of size > 32 elements that contain only strings,
  # symbols, integers and nils are compiled as a self-extracting
  # string.
  def self.large_array_unpack(str)
    %x{
      var array = str.split(","), length = array.length, i;
      for (i = 0; i < length; i++) {
        switch(array[i][0]) {
          case undefined:
            array[i] = nil
            break;
          case '-':
          case '0':
          case '1':
          case '2':
          case '3':
          case '4':
          case '5':
          case '6':
          case '7':
          case '8':
          case '9':
            array[i] = +array[i];
        }
      }
      return array;
    }
  end
end

::Opal

# rubocop:enable Layout/EmptyLineBetweenDefs
