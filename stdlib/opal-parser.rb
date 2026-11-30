# helpers: call, raise
# backtick_javascript: true

# Opal's compiler at runtime: Kernel#eval, Opal.compile, Opal.eval,
# require_remote and <script type="text/ruby"> tags. The compiler is the
# JavaScript one (lib/opal/compiler), linked into the program by the
# builder; Opal::Compiler wraps it with the Ruby compiler's API.

require 'opal/compiler/index.mjs'
require 'opal/version'

module Opal
  class Error < ::StandardError; end
  class CompilationError < Error; end

  class SyntaxError < ::SyntaxError
    attr_accessor :location
  end

  # Compiles Ruby source to JavaScript (the Ruby compiler's API).
  #
  #   compiler = Opal::Compiler.new("puts 1", file: 'x.rb', requirable: true)
  #   compiler.compile  # => JavaScript source
  #   compiler.requires # => ["..."]
  class Compiler
    # The JavaScript module (lib/opal/compiler/index.mjs).
    JS = `Opal.esm["opal/compiler/index"]`

    def self.module_name(path)
      `#{JS}.Compiler.moduleName(#{path})`
    end

    # Ruby options hash -> JS options object
    def self.js_options(options)
      %x{
        var js = {};
        #{options}.forEach(function(value, key) {
          if (value === nil || value == null) return;
          if (value.$$is_hash) value = #{js_options(`value`)};
          else if (value.$$is_string) value = value.valueOf();
          js[key] = value;
        });
        return js;
      }
    end

    def initialize(source, options = {})
      source = `#{::Opal.coerce_to!(source, ::String, :to_str)}.valueOf()`
      @source = source
      @options = options
      js_compiler, js_options = `#{JS}.Compiler`, Compiler.js_options(options)
      # compile-time warnings go to Kernel#warn, as with the Ruby compiler
      `js_options.warning = function(text) { #{::Kernel.warn(`text`)} }`
      # verbose-level parse warnings (duplicated when clauses) follow the
      # live $VERBOSE, exactly as CRuby's parser gates them
      if $VERBOSE == true
        `js_options.verbose_warnings = true`
      end
      @js = `new js_compiler(source, js_options)`
    end

    attr_reader :source, :options

    # rubocop:disable Naming/MemoizedInstanceVariableName
    def compile
      @result ||= begin
        js = @js
        %x{
          try {
            return #{js}.compile();
          } catch (e) {
            if (e.name === "OpalSyntaxError") {
              var error = #{::Opal::SyntaxError.new(`e.message`)};
              error.$location = e.location;
              // CRuby's SyntaxError#path names the source the parser
              // failed on; Opal's ivar is the plain JS property (path)
              if (e.file != null) error.path = e.file;
              // the raw line in the source handed to compile(), for the
              // Kernel#eval bridge's file:line message prefix
              error.$$js_line = e.line;
              throw error;
            }
            throw e;
          }
        }
      end
    end
    # rubocop:enable Naming/MemoizedInstanceVariableName

    alias result compile

    def requires
      `#{@js}.requires`
    end

    def required_trees
      `#{@js}.requiredTrees`
    end

    def autoloads
      `#{@js}.autoloads`
    end

    def source_map
      compile
      SourceMap.new(`#{@js}.sourceMap`)
    end

    # The source map of a compiled file.
    class SourceMap
      def initialize(js)
        @js = js
      end

      def to_h
        `Opal.hash(#{@js}.map())`
      end

      def to_json(*)
        `JSON.stringify(#{@js}.map())`
      end

      def to_data_uri_comment
        `#{@js}.toDataUriComment()`
      end
    end
  end

  def self.compile(source, options = {})
    Compiler.new(source, options).compile
  end

  singleton_class.alias_method :opal_compile, :compile

  # Templates at runtime: .opalerb (compile) and Ruby ERB (render)
  module ERB
    def self.compile(source, file_name = '(erb)')
      Compiler.new(source, file_name).compile
    end

    # Renders a Ruby ERB template (<%= %>, <% %>, <%# %>) in this runtime;
    # the template's code sees no local variables of the caller.
    #
    #   Opal::ERB.render("1 + 1 = <%= 1 + 1 %>") # => "1 + 1 = 2"
    def self.render(source, file_name = '(erb)')
      source = ::Opal.coerce_to!(source, ::String, :to_str)
      %x{
        var js = Opal.esm["opal/compiler/index"];
        try {
          return js.renderErb(source.valueOf(), { file: file_name, run: js.opalErbRunner(Opal) });
        } catch (e) {
          if (e.name === "OpalSyntaxError") #{::Kernel.raise ::SyntaxError, `e.message`};
          throw e;
        }
      }
    end

    class Compiler
      def initialize(source, file_name = '(erb)')
        @source, @file_name = source, file_name
      end

      def prepared_source
        @prepared_source ||= `Opal.esm["opal/compiler/index"].prepareErb(#{@source}, #{@file_name})`
      end

      def compile
        ::Opal.compile prepared_source
      end
    end
  end
end

module Kernel
  def eval(str, binding = nil, file = nil, line = nil)
    str = `Opal.coerce_to_or_raise(#{str}, Opal.String, "to_str")`
    # CRuby's eval type-checks the binding argument before anything else
    # ("wrong argument type proc (expected binding)" - the builtin class
    # names print lowercase for Proc).
    unless binding.nil? || Opal.is_a(binding, ::Binding)
      tname = `#{binding.class.name}`
      tname = "proc" if tname == "Proc"
      ::Kernel.raise ::TypeError, "wrong argument type #{tname} (expected binding)"
    end
    if binding && binding.irb_vars
      # The irb bridge (TOPLEVEL_BINDING and dups): compile with the
      # compiler's irb: option so top-level locals live in Opal.irb_vars
      # and persist across evals, and run the resulting
      # `(function (Opal, self) { ... })(Opal, self);` (irb mode pins self
      # to Opal.top, which for TOPLEVEL_BINDING *is* the receiver; a custom
      # IRB __MAIN__ keeps its object but not its scope). The line argument
      # is honored by padding newlines: the compiler takes no line offset,
      # and the source shift moves the line table the same way (backtraces
      # included).
      source = line && line > 1 ? ("\n" * (line - 1)) + str : str
      fname = file || '(eval)'
      compiling_options = __OPAL_COMPILER_CONFIG__.merge(file: fname, irb: true)
      compiler = Opal::Compiler.new(source, compiling_options)
      code = begin
        compiler.compile
      rescue ::Opal::SyntaxError => e
        `throw Opal.eval_syntax_error(e, fname, #{line})`
      end
      code += compiler.source_map.to_data_uri_comment unless compiling_options[:no_source_map]
      recv = binding.receiver
      # sourceURL names the Function frames `(irb):N` in backtraces like
      # CRuby eval does; the sourceMappingURL comment above is for tooling.
      %x{
        return new Function("self", "return " + String(code) + "\n//# sourceURL=" + fname)(recv)
      }
    end
    # CRuby names a file-less eval after the call site: with a binding, the
    # location the binding was made at, "(eval at FILE:LINE)".
    file ||= `(function () {
      var sl = binding == null ? null : binding.source_location;
      return sl && sl.length ? '(eval at ' + sl[0] + ':' + sl[1] + ')' : '(eval)';
    })()`
    default_eval_options = { file: file, eval: true }
    # eval: coverage measures the string too (Coverage.eval_coverage)
    if `Opal.coverage_eval_on()`
      str = ::Coverage.eval_coverage(str, file, line, default_eval_options)
    end
    # the compiler takes no line offset (as in the irb bridge above):
    # padding newlines shifts the line table, so a def in the string stamps
    # source_location at file + line, as CRuby reports it
    source = line && line > 1 ? ("\n" * (line - 1)) + str : str
    compiling_options = __OPAL_COMPILER_CONFIG__.merge(default_eval_options)
    # the code can use and assign the binding's local variables
    compiling_options[:scope_variables] = binding.local_variables.map(&:to_s) if binding
    compiler = Opal::Compiler.new(source, compiling_options)
    code = begin
      compiler.compile
    rescue ::Opal::SyntaxError => e
      `throw Opal.eval_syntax_error(e, #{file}, #{line})`
    end
    code += compiler.source_map.to_data_uri_comment unless compiling_options[:no_source_map]
    if binding
      binding.js_eval(`code.toString()`)
    else
      %x{
        return (function(self) {
          return eval(code.toString());
        })(self)
      }
    end
  end

  def require_remote(url)
    %x{
      var r = new XMLHttpRequest();
      r.open("GET", url, false);
      r.send('');
    }
    eval `r.responseText`
  end
end

# The Kernel#eval stub copied its singleton at corelib/unsupported time;
# refresh the Kernel singleton onto this real body.
%x{ Opal.kernel_function('eval') }

%x{
  Opal.eval_syntax_error = function (e, file, line) {
    // CRuby reports an eval syntax error with a "file:line: " message
    // prefix, the line offset by eval's line-number argument. The bridge
    // pads the source when the line is above 1, so the compiler's line is
    // already offset; a zero, negative or absent line is applied here.
    // (Ruby nil reaches this as an object: test it, never <=.)
    if (line === Opal.nil) line = null;
    var l = e.$$js_line, msg;
    if (typeof l === 'number') {
      if (line != null && line <= 1) l += line - 1;
      msg = file + ':' + l + ': ' + e.message;
    } else {
      msg = file + ': ' + e.message;
    }
    var err = Opal.Opal.SyntaxError.$new(msg);
    err.path = e.path;
    err.$set_backtrace(e.$backtrace());
    return err;
  };
}

%x{
  Opal.compile = function(str, options) {
    try {
      str = Opal.coerce_to_or_raise(str, Opal.String, "to_str");
      if (options) options = Opal.hash(options);
      return Opal.$opal_compile(str, options);
    }
    catch (e) {
      if (e.$$class === Opal.Opal.SyntaxError) {
        var err = Opal.SyntaxError.$new(e.message);
        err.$set_backtrace(e.$backtrace());
        throw(err);
      }
      else { throw e; }
    }
  };

  Opal['eval'] = function(str, options) {
    if (!options) { options = new Map(); }
    options.set('eval', true);
    return eval(Opal.compile(str, options));
  };

  function run_ruby_scripts() {
    var tag, tags = document.getElementsByTagName('script');

    for (var i = 0, len = tags.length; i < len; i++) {
      tag = tags[i];
      if (tag.type === "text/ruby") {
        if (tag.src)       Opal.Kernel.$require_remote(tag.src);
        if (tag.innerHTML) Opal.Kernel.$eval(tag.innerHTML);
      }
    }
  }

  if (typeof(document) !== 'undefined') {
    if (window.addEventListener) {
      window.addEventListener('DOMContentLoaded', run_ruby_scripts, false);
    }
    else {
      window.attachEvent('onload', run_ruby_scripts);
    }
  }
}
