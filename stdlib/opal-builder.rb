# backtick_javascript: true

# Opal's builder at runtime (Node.js only): Opal::Builder wraps the
# JavaScript builder (lib/opal/compiler/builder), linked into the program.
#
#   builder = Opal::Builder.new
#   builder.append_paths('lib')
#   builder.build('app')
#   builder.to_s # => JavaScript source

require 'opal-parser'
require 'opal/compiler/builder/builder.mjs'

module Opal
  class Builder
    JS = `Opal.esm["opal/compiler/builder/builder"]`

    def self.build(*args, &block)
      new.build(*args, &block).to_s
    end

    def initialize(stubs: [], compiler_options: {}, missing_require_severity: :error)
      js_builder = `#{JS}.Builder`
      js_options = `{
        stubs: #{stubs},
        compilerOptions: #{::Opal::Compiler.js_options(compiler_options)},
        missingRequireSeverity: #{missing_require_severity}
      }`
      @js = `new js_builder(js_options)`
    end

    def append_paths(*paths)
      # node's path API rejects boxed Strings (Dir.pwd, File.join
      # answers): the bridge hands primitives
      `#{@js}.appendPaths(...#{paths}.map(function (p) { return String(p); }))`
      nil
    end

    # Gate on every file the build reads (builder.mjs #read):
    # (absolute path, logical path) => truthy to accept. The value is a
    # JavaScript function living on the wrapped JS Builder.
    def file_filter
      `#{@js}.fileFilter || nil`
    end

    def file_filter=(fn)
      `#{fn} == null ? delete #{@js}.fileFilter : #{@js}.fileFilter = #{fn}`
      nil
    end

    # The load paths in effect (absolute): the Builder's defaults when
    # none were given, plus anything appended.
    def paths
      `#{@js}.paths`.to_a
    end

    # The source files of the built graph, absolute where known: what a
    # revalidating server stats (Opal::Assets).
    def source_files
      `#{@js}.sourceFiles`.to_a
    end

    # The built graph's compiled modules, as a JavaScript map keyed by the
    # runtime name: name -> {path, source}. The keys are exactly the
    # Opal.modules entries of a page that loaded this bundle, so a
    # hot-reloading server (Opal::Assets) diffs two builds of the same
    # graph by these and pushes only the modules that moved.
    def modules_map
      %x{
        var out = {};
        for (var mod of #{@js}.modules) { out[mod.name] = {path: mod.path, source: mod.source}; }
        return out;
      }
    end

    # The file a requirable name resolves to - extension included, absolute
    # where the search paths (or the current directory) answer one - or nil
    # when nothing resolves. It is the Builder's own resolution, so the
    # answer matches what a build of that name would read; a server uses it
    # to decide whether a URL names one of its own files (Opal::Assets).
    def expand_path(path)
      `#{@js}.expandPath(#{path}) ?? nil`
    end

    def build(path, options = {})
      `#{@js}.build(#{path}, #{::Opal::Compiler.js_options(options)})`
      self
    end

    def build_str(source, rel_path, options = {})
      `#{@js}.buildStr(#{source}, #{rel_path}, #{::Opal::Compiler.js_options(options)})`
      self
    end

    def build_require(path, options = {})
      `#{@js}.buildRequire(#{path}, #{::Opal::Compiler.js_options(options)})`
      self
    end

    def to_s
      `#{@js}.toString()`
    end

    def compiled_source(with_source_map: true)
      `#{@js}.compiledSource({ withSourceMap: #{with_source_map} })`
    end

    def output_extension
      `#{@js}.outputExtension`
    end
  end
end
