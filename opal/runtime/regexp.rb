# backtick_javascript: true
# use_strict: true
# opal_runtime_mode: true

require 'runtime/regexp_transpiler.mjs'

module ::Opal
  # Escape Regexp special chars letting the resulting string be used to build
  # a new Regexp.
  def self.escape_regexp(str)
    `Opal.escape_metacharacters(str.replace(/([-[\]\/{}()*+?.^$\\| ])/g, '\\$1'))`
  end

  def self.escape_metacharacters(str)
    %x{
      return str.replace(/[\n]/g, '\\n')
                .replace(/[\r]/g, '\\r')
                .replace(/[\f]/g, '\\f')
                .replace(/[\t]/g, '\\t');
    }
  end

  # Create a global Regexp from a RegExp object and cache the result
  # on the object itself ($$g attribute).
  def self.global_regexp(pattern)
    %x{
      if (pattern.global) {
        return pattern; // RegExp already has the global flag
      }
      if (pattern.$$g == null) {
        // MatchData wants the group indices: the d flag ships them with
        // every exec result
        var fl = pattern.flags.indexOf('d') >= 0 ? pattern.flags : pattern.flags + 'd';
        pattern.$$g = new RegExp(pattern.source, 'g' + fl);
        // keep the Ruby-side annotation on the copy: MatchData#regexp
        // answers this object, and it must inspect and compare like the
        // pattern the program wrote
        if (pattern.$$source != null) { pattern.$$g.$$source = pattern.$$source; }
        if (pattern.$$options != null) { pattern.$$g.$$options = pattern.$$options; }
      } else {
        pattern.$$g.lastIndex = null; // reset lastIndex property
      }
      return pattern.$$g;
    }
  end

  # Transform a regular expression from Ruby syntax to JS syntax.
  def self.transform_regexp(regexp, flags)
    `Opal.esm['runtime/regexp_transpiler'].transformRegexp(regexp, flags)`
  end

  # Onigmo's pattern validation: answers null for a buildable pattern, or
  # the RegexpError message ("<detail>: /<pattern>/") for one it rejects.
  def self.validate_regexp(regexp)
    `Opal.esm['runtime/regexp_transpiler'].validateRegexp(regexp)`
  end

  # Builds the engine RegExp for a transformed pattern, as a member of
  # newtarget's class when one is given (the way Opal's bridged classes
  # build subclass members). A pattern Onigmo reads but JavaScript's u
  # mode rejects (an escape of an ordinary letter, a stray "{") retries
  # without u, which reads those as Onigmo does; anything still
  # unbuildable answers a Ruby RegexpError instead of a raw JavaScript
  # SyntaxError.
  def self.build_engine(pattern, flags, newtarget = undefined)
    %x{
      try {
        return newtarget === undefined || newtarget === nil
          ? new RegExp(pattern, flags)
          : Reflect.construct(RegExp, [pattern, flags], newtarget);
      } catch {
        var soft = flags.replace('u', '');
        if (soft !== flags) {
          try {
            return newtarget === undefined || newtarget === nil
              ? new RegExp(pattern, soft)
              : Reflect.construct(RegExp, [pattern, soft], newtarget);
          } catch { /* fall through to the RegexpError */ }
        }
        #{::Kernel.raise ::RegexpError, `('invalid pattern: /' + pattern + '/')`};
      }
    }
  end

  # Removes the whitespace and comments of an extended (x) regular expression.
  # A multi-line pattern needs it before its newlines are escaped: the
  # stripper drops the whitespace characters, and once they read "\n" they are
  # an escaped newline that the pattern must match.
  def self.strip_extended(regexp)
    `Opal.esm['runtime/regexp_transpiler'].stripExtended(regexp)`
  end

  # Folds the i flag's ASCII case-insensitivity into the pattern itself
  # (see the transpiler), so a part that needs i can sit inside a pattern
  # that does not carry the flag. Answers nil when the fold can not keep
  # the pattern's meaning.
  def self.fold_case_ascii(regexp)
    %x{
      var folded = Opal.esm['runtime/regexp_transpiler'].foldCaseAscii(regexp);
      return folded === null ? nil : folded;
    }
  end

  # Combine multiple regexp parts together
  def self.regexp(parts, flags)
    %x{
      var part;

      if (flags == null) flags = '';

      var ignoreCase = flags.includes('i');

      // CRuby splices an interpolated regexp through its to_s wrapper,
      // (?flags:...): the group keeps the part's alternation and quantifier
      // scope from leaking into the host, and the wrapper carries the part's
      // x mode, which JavaScript has no modifier for. The engine pattern
      // here gets both - the parts are grouped, and an x part is spliced
      // already stripped (the stripping keeps the language, so the answer
      // reads the same). The shown source gets the group too: a source
      // re-embedded into another pattern (Regexp.union re-embeds parts)
      // keeps the scope it had here; string parts stay bare, as in CRuby.
      var rawParts = [], engineParts = [];

      for (var i = 0, ii = parts.length; i < ii; i++) {
        part = parts[i];
        if (part instanceof RegExp) {
          if (part.ignoreCase !== ignoreCase)
            Opal.Kernel.$warn(
              "ignore case doesn't match for " + part.source.$inspect(),
              new Map([['uplevel',  1]])
            )

          var options = part.$$options != null ? part.$$options : part.flags;
          part = part.$$source != null ? part.$$source : part.source;
          if (part === '') part = '(?:)';

          if (options != null && options.includes('x')) {
            engineParts.push('(?:' + Opal.strip_extended(part) + ')');
          } else {
            engineParts.push('(?:' + part + ')');
          }
          // Group the shown source too: a re-embedded source must keep the
          // scope it had here (Regexp.union re-embeds parts), and CRuby's
          // to_s wrapper carries the same group.
          rawParts.push('(?:' + part + ')');
        } else {
          // Only an empty string stands for "no pattern here": a == would
          // also take the number 0, turning /#{0}/ into an empty pattern.
          if (part === '') {
            part = '(?:)';
          } else if (typeof part !== 'string') {
            // Stringify once: joining two arrays would otherwise ask the
            // object for #to_s twice, and an /o literal interpolates the
            // same object on a single evaluation.
            part = Opal.coerce_to(part, Opal.String, 'to_s');
          }
          engineParts.push(part);
          rawParts.push(part);
        }
      }

      // Ruby shows a pattern with the newlines it was written with, so an
      // extended pattern keeps its source as given, and the stripper has to
      // run first: once escape_metacharacters turns a newline into "\n" that
      // reads as an escaped newline the pattern must match. A pattern without
      // x shows its control characters as escapes, so there the escaping comes
      // before the annotation, as it always did.
      // Onigmo checks the pattern before compiling it; so does the
      // factory here, on the joined Ruby source (the engine string below
      // has already been escaped for display).
      var verr = Opal.validate_regexp(rawParts.join(''));
      if (verr !== null && verr !== undefined)
        #{::Kernel.raise ::RegexpError, `verr`};

      var source, engine;
      if (flags.includes('x')) {
        source = rawParts.join('');
        engine = Opal.escape_metacharacters(Opal.strip_extended(engineParts.join('')));
      } else {
        source = Opal.escape_metacharacters(rawParts.join(''));
        engine = Opal.escape_metacharacters(engineParts.join(''));
      }

      // MatchData reads its group positions from the exec result: the d
      // flag ships those indices (the annotation below keeps the Ruby
      // flags, so d never shows in inspect or options)
      var output = Opal.transform_regexp(engine, flags);
      // A \g<call> the expansion pass left in place is a recursive
      // definition (or a called body holding a \k<backref>): the honest
      // error, as Onigmo names it
      if (output[0].indexOf('\\g<') >= 0)
        #{::Kernel.raise ::RegexpError, `('never ending recursion: /' + rawParts.join('') + '/')`};
      var fl = output[1].indexOf('d') >= 0 ? output[1] : output[1] + 'd';
      var regexp = Opal.build_engine(output[0], fl);
      if (source != output[0]) regexp.$$source = source
      if (flags != output[1]) regexp.$$options = flags;
      // Ruby 4.1: a regexp literal is frozen, like Regexp.new
      return Opal.freeze_regexp(regexp);
    }
  end

  # Ruby 4.1 freezes every Regexp. The JS engine object must stay writable
  # (the gsub family drives lastIndex on the pattern it was given), so the
  # freeze is the $$frozen flag every Ruby guard reads, plus the $$g slot
  # the match path writes - never a JavaScript seal.
  def self.freeze_regexp(regexp)
    %x{
      if (!regexp.$$frozen) {
        if (!regexp.hasOwnProperty('$$g')) { Opal.prop(regexp, '$$g', null); }
        regexp.$$frozen = true;
      }
      return regexp;
    }
  end

  # dup/clone: the pattern slots are JavaScript construction-time internals,
  # so an allocate'd copy can never carry them - rebuild the engine pattern
  # in the receiver's class instead (the factory's copy branch, without the
  # initialize re-entry or the freeze). ivars, singleton methods and the
  # frozen state ride on at the Ruby level.
  def self.regexp_copy(regexp)
    %x{
      var klass = regexp.$$class;
      // the engine flags already carry d (the factories add it); copy them
      // whole, and take the engine pattern from the JS source
      var eflags = regexp.flags.indexOf('d') >= 0 ? regexp.flags : regexp.flags + 'd';
      var copy = Opal.build_engine(regexp.source, eflags, klass.$$constructor || klass);
      if (regexp.hasOwnProperty('$$source')) Opal.prop(copy, '$$source', regexp.$$source);
      if (regexp.hasOwnProperty('$$options')) Opal.prop(copy, '$$options', regexp.$$options);
      if (regexp.uninitialized !== undefined) copy.uninitialized = regexp.uninitialized;
      return copy;
    }
  end

  # Regexp has been transformed, so let's annotate the original regexp
  def self.annotate_regexp(regexp, source, options)
    %x{
      regexp.$$source = source;
      regexp.$$options = options;
      // the static literals arrive through here, and Ruby 4.1 freezes
      // them
      return Opal.freeze_regexp(regexp);
    }
  end

  # Annotated empty regexp
  def self.empty_regexp(flags)
    %x{
      var fl = flags == null ? 'd' : (flags.indexOf('d') >= 0 ? flags : flags + 'd');
      return Opal.annotate_regexp(new RegExp(/(?:)/, fl), '', flags == null ? '' : flags);
    }
  end

  # $+: the text matched by the rightmost group that matched. It isn't the
  # last group when that one didn't participate: /a(b)?(c)/ =~ 'ac' gives 'c'
  # and /(a)(b)?/ =~ 'a' gives 'a', not nil.
  def self.last_match_ref(match_data)
    %x{
      var captures = match_data.$captures();
      for (var i = captures.length - 1; i >= 0; i--) {
        if (captures[i] !== nil) return captures[i];
      }
      return nil;
    }
  end
end

::Opal
