# backtick_javascript: true
# helpers: gvars, truthy, raise, respond_to

module ::Warning
  # The warning categories and their default flags. A nil entry follows
  # $VERBOSE like CRuby's :deprecated does until explicitly assigned.
  %x{
    var $categories = Object.create(null);
    // CRuby 4.0.9 fixes the :deprecated flag from the verbose level at
    // BOOT: a later $VERBOSE write changes nothing until an explicit
    // Warning[:deprecated]= (probes: plain -e '$VERBOSE=true;
    // p Warning[:deprecated]' answers false; -w with $VERBOSE=nil later
    // still answers true).
    $categories.deprecated =
      $gvars.VERBOSE !== nil && $gvars.VERBOSE !== undefined && $gvars.VERBOSE !== false;
    $categories.experimental = true;
    $categories.performance = false;
    // CRuby 4.0.9 reads :strict_unused_block as false whenever it was not
    // set true (the READOUT ignores $VERBOSE), and the warning gate is
    // simply "verbose OR category true": assigning false disables nothing
    // (probes; the 'can be disabled' spec example passes on the runtime's
    // per-definition dedup table, not on the category).
    $categories.strict_unused_block = nil;

    Opal.unused_block_warn_p = function () {
      return $categories['strict_unused_block'] === true || $gvars.VERBOSE === true;
    };

    function warn_category(category) {
      if (!category.$$is_string) {
        // CRuby converts through #to_sym; anything else is the TypeError
        if ($respond_to(category, '$to_sym')) {
          category = category.$to_sym();
          if (!category.$$is_string) {
            $raise(Opal.TypeError, 'category must be a Symbol');
          }
        } else {
          $raise(Opal.TypeError, 'category must be a Symbol');
        }
      }
      if (!Object.hasOwn($categories, category)) {
        $raise(Opal.ArgumentError, 'unknown category: ' + category);
      }
      return category;
    }
  }

  def [](category)
    %x{
      var cat = warn_category(category);
      var flag = $categories[cat];
      if (flag === undefined || flag === nil) {
        // :deprecated defaults to the verbose level, the others are static
        var verbose = $gvars.VERBOSE;
        flag = cat === 'deprecated' && verbose !== nil && verbose !== false;
      }
      return flag ? true : false;
    }
  end

  def []=(category, enabled)
    %x{
      var cat = warn_category(category);
      $categories[cat] = $truthy(enabled);
      return enabled;
    }
  end

  def categories
    `Object.keys($categories)`
  end

  def warn(message, category: nil)
    # the sink for warnings: Kernel#warn routes here; a categorized
    # message is gated by its category flag right here (CRuby gates in
    # Warning.warn, not only in Kernel#warn). Write the message as given
    # (no newline added).
    %x{
      if (category !== nil && category !== undefined) {
        if (!self['$[]'](category)) {
          return nil;
        }
      }
      $gvars.stderr.$write(#{message.to_s});
      return nil;
    }
  end

  # CRuby's Warning "extends itself": the methods are instance methods of
  # Warning reachable through its own singleton class ancestors, so a
  # `def Warning.warn` override keeps super pointed at this definition
  # (owner stays Warning).
  extend self
end
