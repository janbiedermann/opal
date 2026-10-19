# backtick_javascript: true
# use_strict: true

class ::Exception < `Error`
  `Opal.prop(self.$$prototype, '$$is_exception', true)`
  `var stack_trace_limit`

  # (skipped while a Node.js startup snapshot is being built: modifying it
  # in the builder script makes Node keep it over --stack-trace-limit; the
  # snapshot's main function restores it, see exe_compiler.mjs)
  `if (!(typeof require === 'function' && require('v8')?.startupSnapshot?.isBuildingSnapshot?.())) Error.stackTraceLimit = 100`

  def self.new(*args)
    %x{
      var message   = (args.length > 0) ? args[0] : nil;
      var error     = new self.$$constructor(message);
      error.name    = self.$$name;
      error.message = message;
      // CRuby attaches #cause at RAISE time (Kernel#raise below), never at
      // construction, so an exception made inside a rescue and raised later
      // answers a nil cause; leave .cause undefined = "never caused".
      Opal.send(error, error.$initialize, args);

      // Error.captureStackTrace() will use .name and .toString to build the
      // first line of the stack trace so it must be called after the error
      // has been initialized.
      // https://nodejs.org/dist/latest-v6.x/docs/api/errors.html
      if (Opal.config.enable_stack_trace && Error.captureStackTrace) {
        // Passing Kernel.raise will cut the stack trace from that point above
        Error.captureStackTrace(error, stack_trace_limit);
      }

      return error;
    }
  end
  `stack_trace_limit = self.$new`

  def self.exception(*args)
    new(*args)
  end

  ##
  # CRuby answers whether the error stream is a terminal here, and it is what
  # #detailed_message and #full_message default their highlight: to. ruby/spec
  # reads it too (`gem`'s command manager prints a failing command's
  # detailed_message, and Exception#full_message builds on #detailed_message).

  def self.to_tty?
    $stderr&.tty? || false
  end

  def initialize(*args)
    # using self.message aka @message to retain compatibility with native exception's message property
    `self.message = (args.length > 0) ? args[0] : nil`
  end

  # Those instance variables are not enumerable.
  def copy_instance_variables(other)
    super
    %x{
      self.message = other.message;
      // only when the source carries one: an undefined own 'cause' would
      // block Kernel#raise's implicit cause attach on the copy
      if (other.hasOwnProperty('cause')) self.cause = other.cause;
      // the raised marker: a copy of a raised exception answers its
      // backtrace, as CRuby's dup shares the raise's trace
      if (other.$$bt_live) self.$$bt_live = true;
      self.stack = other.stack;
    }
  end

  %x{
    // Convert backtrace from any format to Ruby format - CRuby 4's
    // `path:line:in 'label'` shape: no column (Ruby frames never carry one)
    // and single quotes since Ruby 3.4. Opal's own machinery frames
    // (<internal:runtime/*, the legacy corelib/runtime.rb, and the
    // Kernel#raise/fail/caller/caller_locations defs) are dropped: CRuby
    // hides its C-level specials, and the raise position lands on the
    // caller's frame. Methods that CRuby 4 defines in Ruby or C keep their
    // frames (Kernel#tap, Array#each, BasicObject#instance_exec), and
    // corelib frames get CRuby 4's Class#method label.
    var OPAL_BT_HIDDEN_KERNEL = { raise: 1, fail: 1, caller: 1, caller_locations: 1 };

    var OPAL_BT_CORELIB_CLASS = {
      'argf': 'ARGF', 'array': 'Array', 'basic_object': 'BasicObject',
      'binding': 'Binding', 'class': 'Class', 'comparable': 'Comparable',
      'complex': 'Complex', 'data': 'Data', 'dir': 'Dir',
      'enumerable': 'Enumerable', 'enumerator': 'Enumerator', 'env': 'ENV',
      'error': 'Exception', 'file': 'File', 'file_test': 'FileTest',
      'hash': 'Hash', 'io': 'IO', 'kernel': 'Kernel', 'marshal': 'Marshal',
      'math': 'Math', 'method': 'Method', 'module': 'Module',
      'numeric': 'Numeric', 'object': 'Object', 'object_space': 'ObjectSpace',
      'proc': 'Proc', 'process': 'Process', 'random': 'Random',
      'range': 'Range', 'rational': 'Rational', 'regexp': 'Regexp',
      'struct': 'Struct', 'time': 'Time', 'trace_point': 'TracePoint',
      'warning': 'Warning', 'opal/set': 'Set',
      'string/encoding': 'Encoding'
    };

    function correct_backtrace(backtrace) {
      var new_bt = [], m, name, loc, file, lineno;

      for (var i = 0; i < backtrace.length; i++) {
        var line = backtrace[i];
        if (!line || !line.$$is_string) continue;

        name = undefined;
        loc = undefined;

        /* Chromium format */
        if ((m = line.match(/^    at (.*?) \((.*?)\)$/))) {
          name = m[1]; loc = m[2];
        }
        else if ((m = line.match(/^    at (.*?)$/))) {
          loc = m[1];
        }
        /* Node marker (set_backtrace's stored form) and source-map-support's
           rendering (drill's bundle installs prepareStackTrace, so a read of
           .stack arrives pre-formatted, source-mapped, with a column and a
           backtick label): parse both instead of passing the rendering
           through, so the frames still get CRuby 4's shape and filtering */
        else if ((m = line.match(/^  from (.*?)$/))) {
          var rest = m[1], lm;
          if ((lm = rest.match(/^(.*?(?:\d+|unknown))(?::in [`'](.*)')?$/))) {
            loc = lm[1]; name = lm[2];
          } else {
            new_bt.push(rest); continue;
          }
        }
        /* Mozilla/Apple format */
        else if ((m = line.match(/^(.*?)@(.*?)$/))) {
          name = m[1]; loc = m[2];
        }
        else continue;

        // split the file from the line (and V8's column, which Ruby
        // frames never print)
        file = loc; lineno = null;
        if ((m = loc.match(/^(.*?):(\d+)(?::\d+)?$/))) { file = m[1]; lineno = m[2]; }

        if (file.match(/^(<internal:runtime\/|<internal:corelib\/runtime\.rb)/)) continue;
        if (file === '<internal:corelib/kernel.rb>' && OPAL_BT_HIDDEN_KERNEL[name]) continue;

        // a plain method name from a corelib file answers CRuby 4's
        // qualified label; block/helper functions ($$, Opal.modules.x)
        // keep the JS name - the format specs leave the label open
        var cm = file.match(/^<internal:(?:corelib|opal)\/([\w/]+)\.rb>$/);
        if (name !== undefined && cm !== null && OPAL_BT_CORELIB_CLASS[cm[1]] &&
            name.match(/^[\w?!]+$/)) {
          name = OPAL_BT_CORELIB_CLASS[cm[1]] + '#' + name;
        }
        if (name === undefined) name = 'undefined';

        new_bt.push(file + (lineno !== null ? ':' + lineno : '') + ":in '" + name + "'");
      }

      return new_bt;
    }

    // the raise-captured stack (raw V8 lines, or source-map-support's
    // rendering under drill) into Ruby frame Strings
    function backtrace_frames(self) {
      var stack = self.stack;
      if (stack !== undefined && stack.$$is_string) return correct_backtrace(stack.split("\n"));
      if (stack) return correct_backtrace(stack);
      return [];
    }
  }

  def backtrace
    %x{
      if (self.backtrace !== undefined) {
        // nil is a valid backtrace
        return self.backtrace;
      }

      // an exception that was never raised (and never given a backtrace)
      // answers nil, as CRuby does: the JS Error's .stack is born with the
      // object and cannot mark "has a backtrace" by itself
      if (!self.$$bt_live) { return nil; }

      // lazy fill from the raise's captured trace
      return self.backtrace = backtrace_frames(self);
    }
  end

  def backtrace_locations
    %x{
      // CRuby's two-slot model: the exception carries frame Strings and
      // Locations separately. Locations exist only when the exception was
      // raised (filled from the raise's captured trace, like the Strings)
      // or when set_backtrace was given Locations; a backtrace written as
      // plain Strings leaves this slot nil. The array is memoized, so the
      // spec's mutation of it (unshift) persists.
      if (self.$$bt_locs_set) return self.backtrace_locations;
      if (!self.$$bt_live) return nil;

      var frames = self.backtrace !== undefined ? self.backtrace : backtrace_frames(self);
      if (frames === nil || frames === undefined || frames === null) return nil;
      // the Location class only exists once stdlib/thread loaded; without
      // it there is nothing to build (as before)
      var $Thread = Opal.const_get_relative([], 'Thread', true);
      if (!$Thread) return nil;

      var locs = [];
      for (var i = 0; i < frames.length; i++) {
        locs.push(#{::Thread::Backtrace::Location.new(`frames[i]`)});
      }
      self.backtrace_locations = locs;
      self.$$bt_locs_set = true;
      return locs;
    }
  end

  def cause
    `self.cause || nil`
  end

  def exception(*args)
    # CRuby's C #exception is variadic: Kernel#raise passes the remaining
    # raise arguments through (raise exc, msg, backtrace calls
    # exc.exception(msg, backtrace) and the extra argument is ignored), so
    # this stays splat-shaped and never takes an arity error.
    %x{
      var str = (args.length > 0) ? args[0] : nil;
      if (str === nil || self === str) {
        return self;
      }

      var cloned = #{clone};
      cloned.message = str;
      if (self.backtrace) cloned.backtrace = Array.from(self.backtrace);
      cloned.stack = self.stack;
      // copy the cause slot only when the source has one: an undefined
      // own-property would block Kernel#raise's implicit cause attach
      if (self.hasOwnProperty('cause')) cloned.cause = self.cause;
      return cloned;
    }
  end

  # not using alias message to_s because you need to be able to override to_s and have message use overridden method, won't work with alias
  def message
    to_s
  end

  # Builds the message CRuby shows for an uncaught exception: the message with
  # the class of the exception beside it. A message-less exception answers its
  # own name - except a message-less RuntimeError, what a bare `raise` builds,
  # which has nothing to say and answers "unhandled exception"; an anonymous
  # class names itself with its #inspect and drops the parenthesised part when
  # there is a message. A message spanning several lines carries the class on
  # its first line only. Only the highlight: keyword means anything - the
  # escape control sequences being the ones Exception#full_message already
  # uses - and other keywords are ignored.

  def detailed_message(highlight: false, **_others)
    # full_message validates too, but #detailed_message is public API and
    # CRuby answers the ArgumentError here as well
    unless `highlight === true || highlight === false || highlight === nil`
      ::Kernel.raise ::ArgumentError, "expected true or false as highlight: #{highlight.inspect}"
    end
    highlight = false if highlight.nil?
    bold, bold_underline, reset = highlight ? ["\e[1m", "\e[1;4m", "\e[m"] : ['', '', '']

    message = to_s
    klass = self.class
    name = klass.name

    if message.empty?
      return "#{bold_underline}#{klass == RuntimeError ? 'unhandled exception' : (name || klass.inspect)}#{reset}"
    end

    head, _sep, tail = message.partition("\n")

    if name
      head = "#{bold}#{head} (#{bold_underline}#{name}#{reset}#{bold})#{reset}"
    else
      head = "#{bold}#{head}#{reset}"
    end

    return head if tail.empty?

    # the lines after the first are shown as they were written, each highlighted
    # on its own; an empty one keeps only its newline
    "#{head}\n#{tail.split("\n").map {|line| line.empty? ? line : "#{bold}#{line}#{reset}" }.join("\n")}"
  end

  def full_message(kwargs = nil)
    unless defined? Hash
      # We are dealing with an unfully loaded Opal library, so we should
      # do with as little as we can.

      return "#{@message}\n#{`self.stack`}"
    end

    kwargs ||= {}
    kwargs[:highlight] = self.class.to_tty? unless kwargs.include?(:highlight)
    kwargs[:order] = :top unless kwargs.include?(:order)
    highlight, order = kwargs[:highlight], kwargs[:order]
    kwargs.delete(:order)
    highlight = false if highlight.nil?

    unless `highlight === true || highlight === false`
      ::Kernel.raise ::ArgumentError, "expected true or false as highlight: #{highlight}"
    end

    unless `order == "top" || order == "bottom"`
      ::Kernel.raise ::ArgumentError, "expected :top or :bottom as order: #{order}"
    end

    if highlight
      bold_underline = "\e[1;4m"
      bold = "\e[1m"
      reset = "\e[m"
    else
      bold_underline = bold = reset = ''
    end

    # a native JS error (never through Kernel#raise) has no live backtrace:
    # fall back to caller before trying to copy the nil
    bt = `#{backtrace} == nil || #{backtrace} === undefined ? null : Array.from(#{backtrace})`
    bt = caller if `bt == null || bt == nil || bt == ''`
    first = bt.shift

    # the message part is #detailed_message's, so that an exception can
    # override that one method and restyle itself; the keyword arguments that
    # are not full_message's own travel on to it, #order does not. An exception
    # without #detailed_message at all (undef'd on its singleton) or one
    # answering nil gets Exception's default message, and a non-String answer
    # is String() converted - to_str first, to_s else, as CRuby's does
    dm = respond_to?(:detailed_message) ? detailed_message(**kwargs) : nil
    if dm.nil?
      dm = ::Exception.instance_method(:detailed_message).bind_call(self, **kwargs)
    elsif `typeof dm !== 'string'`
      dm = String(dm)
    end
    # an empty visible stack (a native error caught at an async boundary):
    # print just the message line, there is no location to prefix it with
    if `first === undefined`
      msg = "#{dm}\n"
    else
      msg = "#{first}: #{dm}\n"
    end

    msg += `bt.map((loc) => "\tfrom "+loc+"\n").join("")`

    msg += cause.full_message(highlight: highlight) if cause

    if order == :bottom
      # every line keeps its newline, so the last line reads as a line: the
      # split drops the empty one after the final "\n", the join puts the
      # separators back and the added one closes the last line
      msg = "#{bold}Traceback#{reset} (most recent call last):\n" +
        msg.split("\n").reverse.join("\n") + "\n"
    end

    msg
  end

  def inspect
    as_str = to_s
    as_str.empty? ? self.class.to_s : "#<#{self.class.to_s}: #{to_s}>"
  end

  def set_backtrace(backtrace)
    %x{
      var valid = true, i, ii;

      // CRuby's two slots reset together: a written backtrace leaves the
      // Locations nil unless the argument itself carried Locations. Delete
      // rather than assign nil: an Exception's ivars are visible to
      // Marshal.dump, and CRuby's stream has no @backtrace_locations slot
      // for a plain String backtrace.
      delete self.backtrace_locations;
      self.$$bt_locs_set = false;

      if (backtrace === nil) {
        self.backtrace = nil;
        self.stack = '';
      } else if (backtrace.$$is_string) {
        self.backtrace = [backtrace];
        self.stack = '  from ' + backtrace;
      } else {
        if (backtrace.$$is_array) {
          // CRuby also accepts an Array of Thread::Backtrace::Location; the
          // marker property is set by stdlib/thread.rb, and such an object
          // cannot exist unless that file loaded, so a duck check is enough.
          // Convert into a copy: CRuby never rewrites the caller's array,
          // and the specs keep using the Locations after setting them
          var converted = null;
          for (i = 0, ii = backtrace.length; i < ii; i++) {
            if (!backtrace[i].$$is_string) {
              if (backtrace[i].$$is_location) {
                if (converted === null) { converted = backtrace.slice(0); }
                converted[i] = backtrace[i].$to_s();
                self.$$bt_locs_set = true;
                self.backtrace_locations = backtrace;
              } else {
                valid = false;
                break;
              }
            }
          }
          if (converted !== null) backtrace = converted;
        } else {
          valid = false;
        }

        if (valid === false) {
          #{::Kernel.raise ::TypeError, 'backtrace must be an Array of String or an Array of Thread::Backtrace::Location'}
        }

        self.backtrace = backtrace;
        self.stack = backtrace.map(i => '  from ' + i).join("\n");
      }

      return backtrace;
    }
  end

  # CRuby's exc_equal: identity, or the same class plus message and backtrace
  # compared. Two never-raised exceptions carry nil backtraces, which is what
  # makes the no-backtrace examples hold.
  def ==(other)
    return true if `self === other`
    return false unless self.class == other.class
    message == other.message && backtrace == other.backtrace
  end

  def to_s
    # using self.message aka @message to retain compatibility with native exception's message property
    (@message && @message.to_s) || self.class.to_s
  end
end

# keep the indentation, it makes the exception hierarchy clear
class ::ScriptError       < ::Exception; end

# CRuby's SyntaxError carries the file the bad source came from (@path,
# filled by the parser; nil when constructed directly). opal-parser sets
# it from the JS compiler error's file.
class ::SyntaxError < ::ScriptError
  attr_reader :path
end

class ::LoadError           < ::ScriptError; end
class ::NotImplementedError < ::ScriptError; end

class ::NoMemoryError     < ::Exception; end
class ::SecurityError     < ::Exception; end
class ::SystemStackError  < ::Exception; end

class ::StandardError     < ::Exception; end
class ::EncodingError       < ::StandardError; end
class ::ZeroDivisionError   < ::StandardError; end
class ::NameError           < ::StandardError; end
class ::NoMethodError         < ::NameError; end
class ::RuntimeError        < ::StandardError; end
class ::FrozenError           < ::RuntimeError; end
class ::LocalJumpError      < ::StandardError; end
class ::TypeError           < ::StandardError; end
class ::ArgumentError       < ::StandardError; end
class ::UncaughtThrowError    < ::ArgumentError; end
class ::IndexError          < ::StandardError; end
class ::StopIteration         < ::IndexError
  attr_reader :result
end
class ::ClosedQueueError        < ::StopIteration; end
class ::RangeError          < ::StandardError; end
class ::FloatDomainError      < ::RangeError; end
class ::IOError             < ::StandardError; end
class ::EOFError              < ::IOError; end
class ::SystemCallError     < ::StandardError; end
class ::RegexpError         < ::StandardError; end
class ::ThreadError         < ::StandardError; end
class ::FiberError          < ::StandardError; end

::Object.autoload :Errno, 'corelib/error/errno'

class ::SystemExit < ::Exception
  attr_reader :status

  def initialize(status = true, message = nil)
    if message.nil? && status.is_a?(::String)
      message = status
      status = 0
    end
    super(message || 'SystemExit')
    @status = if status == true
                0
              elsif status == false
                1
              else
                `Opal.coerce_to(status, #{::Integer}, 'to_int')`
              end
  end

  def success?
    @status.nil? ? nil : @status == 0
  end
end

class ::SignalException < ::Exception
  # CRuby 4's shape (error.c esignal_init): #signm is an ALIAS of #message,
  # and the argument split is per receiver class:
  # - SignalException: exactly 1 argument - a signal number (message defaults
  #   to the canonical "SIGNAME", unknown numbers answer ArgumentError
  #   'invalid signal number (N)') or a signal name (unknown names answer
  #   "unsupported signal 'SIGnope'"). A 2nd argument accompanies the NUMBER
  #   form only (the name form then answers 'wrong number of arguments
  #   (given 2, expected 1)'); it becomes the message verbatim, and nil
  #   leaves Exception's class-name default in place.
  # - Interrupt: 0..1 free-form arguments, signo pinned to SIGINT, message
  #   verbatim (nil/absent answers "Interrupt", never validated).
  # The arity errors are raised by hand (a *args signature, so both the -A
  # and plain call conventions answer the same text).
  attr_reader :signo

  def initialize(*args)
    if self.is_a?(::Interrupt)
      unless args.length <= 1
        raise(::ArgumentError, "wrong number of arguments (given #{args.length}, expected 0..1)")
      end
      @signo = ::Signal.list['INT'] || 2
      # (the $raise bridge pads with JS undefined, not Opal nil)
      super(`args.length < 1 || args[0] == null || args[0] === nil ? 'Interrupt' : args[0]`)
      return
    end
    raise(::ArgumentError, 'wrong number of arguments (given 0, expected 1)') if `args.length < 1`
    sign = args[0]
    if sign.is_a?(::Integer)
      nm = ::Signal.list.key(sign)
      unless nm
        raise(::ArgumentError, "invalid signal number (#{sign})")
      end
      @signo = sign
      if args.length > 1
        # the 2nd argument is the message verbatim; nil leaves the Exception
        # default (the class name) standing
        super(args[1])
        return
      end
      super('SIG' + nm)
    else
      unless args.length <= 1
        raise(::ArgumentError, 'wrong number of arguments (given 2, expected 1)')
      end
      name = sign.to_s
      bare = name.start_with?('SIG') ? name[3..] : name
      unless (@signo = ::Signal.list[bare])
        raise(::ArgumentError, "unsupported signal 'SIG#{name}'")
      end
      super('SIG' + bare)
    end
  end

  alias signm message
end

class ::Interrupt < ::SignalException
end

class ::FrozenError < ::RuntimeError
  attr_reader :receiver

  # message defaults to nil, as CRuby's does (FrozenError.new works with no
  # arguments), so raise FrozenError with no message never takes an arity error
  def initialize(message = nil, receiver: nil)
    super message
    @receiver = receiver
  end
end

class ::UncaughtThrowError < ::ArgumentError
  attr_reader :tag, :value

  def initialize(tag, value = nil)
    @tag = tag
    @value = value

    super("uncaught throw #{@tag.inspect}")
  end
end

class ::NameError
  attr_reader :name

  # message defaults to nil (CRuby's NameError.new takes no required
  # argument), so raise NameError with no message never takes an arity error.
  # The receiver slot is filled by the lookup paths that know the base
  # (private-constant gates); an unfilled slot answers CRuby's ArgumentError
  # (the KeyError 'no receiver is available' shape).
  def initialize(message = nil, name = nil, receiver: nil)
    super message
    @name = name
    @receiver = receiver
  end

  def receiver
    return @receiver if @receiver != nil
    ::Kernel.raise(::ArgumentError, 'no receiver is available')
  end
end

class ::NoMethodError
  attr_reader :args

  %x{
    // CRuby's receiver description for NoMethodError messages: named
    // classes/modules by #name, anonymous ones by their default
    // representation; instances by "an instance of" plus their class,
    // and an object that has singleton methods keeps the default-object
    // shape, named by its real class. #inspect is never sent to the
    // receiver itself while formatting, so a custom receiver #inspect
    // stays uncalled (the ruby/spec pin).
    function nme_default_of(obj) {
      // the default representation of an object, for the singleton and
      // anonymous shapes; Opal primitives (nil/true/false/numbers) have
      // no #inspect method, so guard the send
      if (obj == null || obj.$$is_boolean || obj.$$is_number)
        return String(obj);
      return String(Opal.$inspect(obj));
    }

    function nme_receiver_desc(recv) {
      if (recv === nil)
        return 'nil';
      if (recv === true)
        return 'true';
      if (recv === false)
        return 'false';
      if (recv.$$is_a_module) {
        if (recv.$$is_singleton) {
          var attached = recv.$$singleton_of;
          if (attached != null && attached !== nil)
            return 'class #<Class:' + nme_default_of(attached) + '>';
          return 'class #<Class:0x...>';
        }
        // Module#name answers nil for an anonymous class/module (and
        // whatever a `def self.name` override answers - CRuby's message
        // reads #name too)
        var nm = recv.$name();
        if (nm === nil || typeof nm !== 'string')
          return (recv.$$is_class ? 'class ' : 'module ') + nme_default_of(recv);
        return (recv.$$is_class ? 'class ' : 'module ') + nm;
      }
      var klass = recv.$$class;
      // an object with singleton methods keeps CRuby's default-object
      // shape: #<RealClass:0x...>, named by the real class, not the meta
      if (recv.$$meta) {
        var rnm = klass != null && klass.$$is_class ? klass.$name() : nil;
        var repr = nme_default_of(recv);
        // Opal renders such an object #<#<Class:0x10>:0x14>; keep the id
        // and name it with the real class (a custom #inspect answer is
        // kept as it stands)
        if (typeof rnm === 'string' && repr.indexOf('#<#<') === 0) {
          var tail = repr.match(/:0x[0-9a-f]+>$/);
          return '#<' + rnm + (tail ? tail[0].slice(1) : '') + '>';
        }
        return repr;
      }
      if (klass != null && klass.$$is_class) {
        var knm = klass.$name();
        if (typeof knm === 'string')
          return 'an instance of ' + knm;
        return 'an instance of ' + nme_default_of(klass);
      }
      return 'an instance of ' + nme_default_of(recv);
    }
  }

  def initialize(message = nil, name = nil, args = [], receiver: nil, super_method: nil, visibility: nil)
    super message, name
    @args = args
    @receiver = receiver
    # set by Opal.find_super for a super with no superclass method: the
    # message reads "no superclass method" instead of "undefined method"
    @super_method = super_method
    # set by Kernel#public_send for a private/protected answer: the message
    # reads "private method 'x' called for ..." (CRuby's shape)
    @visibility = visibility
  end

  # CRuby raises when the receiver slot was never filled; a receiver
  # that really is nil (or the receiver: nil default) answers nil.
  # (Opal stores ivars as plain JS properties and nil-ivars are not
  # distinguishable from absent ones, so the nil receiver kwarg doubles
  # as "no receiver given" - CRuby's ArgumentError answer survives.)
  def receiver
    return @receiver if @receiver != nil
    ::Kernel.raise ::ArgumentError, 'no receiver is available'
  end

  # The message is built lazily here (not at raise time), and it calls
  # neither #inspect on the receiver nor on its class: CRuby formats
  # named classes with #name and anonymous shapes with the class's
  # default representation. (Opal ivars are plain JS properties, and a
  # message-less exception leaves the JS Error's own message undefined.)
  def message
    %x{
      var msg = self.message;
      if (msg != null && msg !== undefined && msg !== nil)
        return msg;
      var mid = self.name;
      if (mid == null || mid === undefined)
        return '';
      mid = String(mid);
      var recv = self.receiver;
      if (recv === undefined)
        recv = nil;
      // CRuby's private/protected-call message (Kernel#public_send raises
      // this shape; "called for", not "for")
      var vis = self.visibility;
      if (vis != null && vis !== undefined && vis !== nil)
        return vis + " method `" + mid + "' called for " + nme_receiver_desc(recv);
      // CRuby's super-without-superclass-method message (the only case
      // that spells it this way, and it keeps the call form as prefix)
      var lead = self.super_method === true ? 'super: no superclass method' : 'undefined method';
      return lead + " `" + mid + "' for " + nme_receiver_desc(recv);
    }
  end
end

class ::KeyError < ::IndexError
  def initialize(message = nil, receiver: nil, key: nil)
    super(message)
    @receiver = receiver
    @key = key
  end

  def receiver
    @receiver || ::Kernel.raise(::ArgumentError, 'no receiver is available')
  end

  def key
    @key || ::Kernel.raise(::ArgumentError, 'no key is available')
  end
end

class ::LocalJumpError
  attr_reader :exit_value, :reason

  def initialize(message = nil, exit_value = nil, reason = :noreason)
    super message
    @exit_value = exit_value
    @reason = reason
  end
end

module ::Opal
  module Raw
    class Error
    end
  end

  class RetryException < ::Exception; end
end

module ::JS
  def self.const_missing(const)
    if const == :Error
      warn '[Opal] JS::Error class has been renamed to Opal::Raw::Error and will change semantics in Opal 2.1. ' \
           'To ensure forward compatibility, please update your rescue clauses.'

      ::Opal::Raw::Error
    else
      super
    end
  end
end
