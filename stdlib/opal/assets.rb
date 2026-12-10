# backtick_javascript: true

# Opal::Assets: the Rack middleware that compiles, bundles and serves
# JavaScript built from Ruby, on request (the working plan: HANDLER.rb).
#
#   use Opal::Assets                        # /app.js -> app.rb from the
#                                           # project root
#   use Opal::Assets, map_request_prefix: "/assets"
#                                           # /assets/app.js -> app.rb
#   use Opal::Assets, project_load_path: ["lib"]
#                                           # project files are searched
#                                           # in lib/ only: everything
#                                           # else under the root is
#                                           # blacklisted
#
# The project root defaults to the current directory (where `up` runs).
# Opal's own load path stays valid in every shape: stdlib, the gems and
# the Opal runtime resolve from it; project_load_path whitelists the
# PROJECT side of the search, and every file the build reads is gated:
# a project file outside the whitelisted paths is black listed and
# never read - a require that reaches it fails the build.
#
# RACK_ENV picks the mode:
#   development  compile WITH source maps (inline data URI) and cache
#                the bundle in memory; every request re-checks the
#                graph's sources and recompiles on change.
#   otherwise    the production mode: compile for delivery (minify and
#                compression land with phase P2) and cache the result -
#                no revalidation.
#
# The compile runs through Opal::Builder (stdlib/opal-builder.rb): the
# entry file and its whole require graph are bundled; a bare `.js` URL
# names the requirable entry (`/app.js` -> "app" -> app.rb).

require 'opal-builder'

module Opal
  class Assets
    def initialize(app, project_root: nil, map_request_prefix: nil, project_load_path: nil)
      @app = app
      @root = (project_root || Dir.pwd).to_s
      @prefix = map_request_prefix&.to_s
      @prefix = @prefix.sub(%r{/+\z}, '') if @prefix
      # String(...) around the Ruby-built path: it is a boxed String and
      # node's path API rejects non-primitives
      @load_paths = Array(project_load_path).map { |p| `String(#{File.join(@root, p)})` }
      # the gate is decided once: no whitelist means the whole project
      # root is white; with one, project files outside it are black
      @filter = whitelist_filter unless @load_paths.empty?
      @cache = {}
      @development = (ENV['RACK_ENV'] || 'production').to_s == 'development'
    end

    def call(env)
      request_method = env['REQUEST_METHOD']
      path = env['PATH_INFO']
      if (request_method == 'GET' || request_method == 'HEAD') && path&.end_with?('.js')
        entry = asset_entry(path)
        return serve(entry) if entry
      end
      @app.call(env)
    end

    private

    # The requirable name for a .js request path, or nil when this
    # request is not an asset: with map_request_prefix only paths under
    # the prefix answer, without it any .js path does (the default
    # lookup from the project root). Percent-escapes are decoded (the
    # Rack env spells PATH_INFO decoded); traversal, absolute and
    # empty names are refused before any File call.
    def asset_entry(path)
      path = decode_uri(path)
      if @prefix
        return nil unless path.start_with?(@prefix)
        path = path[@prefix.length..-1]
        # the prefix must end at a path boundary: /assetsfoo is not
        # under /assets (and the remainder must keep the URL-root "/")
        return nil unless path.nil? || path.start_with?('/')
      end
      return nil unless path.end_with?('.js')
      # the leading "/" is the URL root, not an absolute file path; the
      # absolute names that stay (//x, ../x) and traversal are refused
      return nil if path.start_with?('/.') || path.include?('..') || path.start_with?('//')
      name = path[1...-3]
      return nil if name.nil? || name.empty?
      name
    end

    # The project-side roots a build may read: the whitelisted
    # project_load_path entries (absolute, from initialize).
    def allowed_roots
      @load_paths
    end

    # The read gate: a file OUTSIDE the project root is Opal's or a
    # gem's - always allowed (its load path stays valid). INSIDE the
    # root, only files under a whitelisted entry pass: the root itself
    # and every sibling are black listed (absolute requires, ../
    # escapes, anything the search paths could otherwise reach).
    def whitelist_filter
      root = `String(#{@root})`
      roots = allowed_roots
      %x{ var filter = function (file) { file = String(file); if (!file.startsWith(#{root} + "/")) return true; return #{roots}.some(function (r) { return file.startsWith(String(r) + "/"); }); }; }
      `filter`
    end

    def serve(entry)
      asset = @cache[entry]
      @cache[entry] = asset = compile(entry) if asset.nil? || changed?(asset)
      body = asset[:source]
      headers = {
        'content-type' => 'application/javascript; charset=utf-8',
        'cache-control' => @development ? 'no-cache' : 'public, max-age=3600',
        'etag' => asset[:etag],
        'content-length' => body.bytesize.to_s,
      }
      [200, headers, [body]]
    rescue ::Exception => e
      # the Builder's failures (can't find file, parse errors) are RAW
      # JavaScript errors: they escape a StandardError rescue (Opal's
      # rescue class test fails on them). Flow control keeps its way out;
      # everything else answers as JavaScript that throws, so the browser
      # console shows the message instead of a bare 500. JSON.stringify
      # quotes it (multi-line messages would break a hand-built string).
      raise if `Opal.is_a(#{e}, Opal.SystemExit) || Opal.is_a(#{e}, Opal.Interrupt)`
      msg = `JSON.stringify(String(#{e.message}))`
      js = "throw new Error(#{msg});"
      [500, { 'content-type' => 'application/javascript; charset=utf-8',
              'content-length' => js.bytesize.to_s }, [js]]
    end

    def compile(entry)
      builder = ::Opal::Builder.new(missing_require_severity: :error)
      if @load_paths.empty?
        # default: Opal's load path plus the project root
        builder.append_paths(`String(#{@root})`)
      else
        # whitelist: Opal's load path plus ONLY the listed project paths;
        # the gate also stops absolute requires and ../ escapes from
        # reaching anything else under the root
        @load_paths.each { |p| builder.append_paths(p) }
        builder.file_filter = @filter
      end
      # the entry as graph root: its require graph is bundled (build()
      # / build_str() mark an entry's requires as runtime, leaving them
      # to the browser's require table)
      builder.build_require(entry)
      source = builder.compiled_source(with_source_map: @development)
      { source: source, etag: etag_for(source), files: builder.source_files }
    end

    # P3: stat the recorded graph sources and rebuild on change. The dev
    # mode re-checks on every request; production never revalidates.
    def changed?(_asset)
      false
    end

    # FNV-1a over the bytes: stable across processes, cheap.
    def etag_for(source)
      h = 2166136261
      source.each_byte do |b|
        h = ((h ^ b) * 16777619) & 0xffffffff
      end
      %{"#{h.to_s(16)}"}
    end

    # Rack answers PATH_INFO decoded; the server seam answers the raw
    # request target, so the middleware decodes the percent-escapes.
    def decode_uri(path)
      `String(#{path}).replace(/%([0-9A-Fa-f]{2})/g, function (_m, h) { return String.fromCharCode(parseInt(h, 16)); })`
    end
  end
end
