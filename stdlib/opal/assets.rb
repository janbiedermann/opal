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
#                the bundle in memory; every request re-stats the
#                graph's sources and recompiles on change.
#   otherwise    the production mode: compile for delivery (terser
#                compression through cli/minify.mjs' minifyJsSync - no
#                name mangling, Opal's runtime leans on its $$ names)
#                plus a gzip variant served to clients that accept it;
#                cache the bytes - no revalidation.
#
# Both modes answer a conditional request: an If-None-Match naming the
# asset's etag (or `*`) returns 304 with no body.
#
# In development the middleware also runs a LIVE channel: a browser
# page including /__opal_live__/client.js gets a WebSocket back to the
# server (the rack.upgrade surface of the up handler), and the
# middleware re-stats the compiled graphs every 250 ms and pushes only
# the modules whose compiled source moved - the page patches itself.
# What cannot be patched in place (a changed graph shape, a failed
# build, an update the page cannot apply) answers a reload frame and
# the page takes the whole bundle. (Opal::HtmlReload, stdlib/
# opal/html_reload.rb, attaches its HTML watches to the same channel.)
#
# The compile runs through Opal::Builder (stdlib/opal-builder.rb): the
# entry file and its whole require graph are bundled; a bare `.js` URL
# names the requirable entry (`/app.js` -> "app" -> app.rb).

require 'opal-builder'
# the terser seam of the CLI, linked into the bundle by js_linker; its
# terser itself is createRequire'd from compilerHome() at first use (the
# checkout tree or the unpacked payload of a standalone exe)
require 'opal/compiler/cli/minify.mjs'

module Opal
  class Assets
    MINIFY = `Opal.esm["opal/compiler/cli/minify"]`

    # The cap of the refused-entry memo (see owns_entry?).
    REJECTED_MEMO_MAX = 1024

    # The dev live channel (see the live_* methods): the WebSocket path
    # the middleware claims for upgrades, the client script's URL and
    # the poll interval re-statting the compiled graphs.
    LIVE_PATH = '/__opal_live__'
    LIVE_CLIENT_PATH = '/__opal_live__/client.js'
    LIVE_POLL_MS = 250

    class << self
      # The live channel of this process, set when a dev Opal::Assets
      # initializes. The poll's interval is one JS timer (process-wide
      # already), so one handle can be too: other dev middlewares that
      # watch files OUTSIDE the require graphs (Opal::HtmlReload) attach
      # their watches to the channel through it.
      attr_accessor :live_channel

      # Watches registered before any channel existed: Rack builds the
      # stack inside-out, so a `use Opal::HtmlReload` written after
      # `use Opal::Assets` initializes FIRST and finds no channel yet
      # (and the upgrade requests for the channel never descend the
      # chain, since this middleware answers them itself). Entries are
      # [watcher, reason]; a dev Assets adopts them at its own
      # initialize by calling watcher.attach(reason, self).
      def pending_live_watches
        @pending_live_watches ||= []
      end
    end

    # The file's shared JavaScript helpers: a statement x-string in the
    # class body splices them into the class-body scope, where every
    # method x-string below closes over them. node's fs for the dev
    # revalidation (the Ruby File API would be handed node's paths as
    # boxed Strings), and the conditional-request match.
    %x{
      function opal_assets_mtime(fs, file) {
        try { return fs.statSync(file).mtimeMs; } catch (err) { return -1; }
      }
      function opal_assets_mtimes(paths) {
        var fs = require("fs");
        var stamps = {};
        for (var path of paths) { stamps[String(path)] = opal_assets_mtime(fs, String(path)); }
        return stamps;
      }
      function opal_assets_changed(stamps) {
        var fs = require("fs");
        var names = Object.keys(stamps || {});
        // a build that failed before reading anything knows no file names:
        // the only honest answer is to try again
        if (names.length === 0) { return true; }
        for (var file of names) {
          if (opal_assets_mtime(fs, file) !== stamps[file]) { return true; }
        }
        return false;
      }
      function opal_assets_merge_stamps(into, from) {
        for (var file in from) { into[file] = from[file]; }
        return into;
      }
      function opal_assets_inm(header, etag) {
        if (header === "*") { return true; }
        var want = etag.replace(/^W\//, '');
        // our etags are quoted hex, so a comma split cannot cut one
        return header.split(/\s*,\s*/).some(function (cand) { return cand.replace(/^W\//, '') === want; });
      }
      function opal_assets_is_file(path) {
        try { return require("fs").statSync(path).isFile(); } catch (err) { return false; }
      }
      // The live channel's poll: one interval while any live client is
      // connected. The tick is wrapped in a JS try/catch: a throw inside
      // a timer callback would otherwise reach the runtime's uncaught
      // handler and take the server down mid-edit.
      var opal_assets_live_timer = null;
      function opal_assets_live_start(interval, tick) {
        if (opal_assets_live_timer !== null) { return; }
        opal_assets_live_timer = setInterval(function () { try { tick.$call(); } catch (err) { /* the poll never takes the server down (a raw JS object in the graph state has no Ruby methods: a raise here is a bug, not a crash) */ } }, interval);
      }
      function opal_assets_live_stop() {
        if (opal_assets_live_timer !== null) { clearInterval(opal_assets_live_timer); opal_assets_live_timer = null; }
      }
      // Diff two builds of one graph (the Builder modules maps): the
      // modules whose compiled source moved, or false when the graph's
      // SHAPE changed - a module added or gone, so the page cannot be
      // patched in place and has to reload. (false, not null: a JS null
      // reaching Ruby is neither nil nor false, and dies on any message.)
      function opal_assets_swap(before, after) {
        if (!before) { return false; }
        var names = Object.keys(after);
        if (names.length !== Object.keys(before).length) { return false; }
        var changed = [];
        for (var name of names) {
          if (!Object.hasOwn(before, name)) { return false; }
          if (before[name].source !== after[name].source) { changed.push({name: name, source: after[name].source}); }
        }
        return changed;
      }
      // The frames. An update carries the moved modules and the page
      // patches itself; a reload asks for the whole bundle, which is also
      // the fallback for an update the page could not apply. The entry
      // name rides along: a page replays it after the swapped modules, so
      // the app's own top-level work happens again (a changed class with
      // nobody calling it would otherwise show nothing). `seq` orders the
      // frames: a client ignores any frame older than the last it handled,
      // so an ack and a broadcast can never both reload one page.
      function opal_assets_reload_frame(seq, reason) { return JSON.stringify({type: "reload", seq: seq, reason: reason}); }
      function opal_assets_update_frame(seq, entry, modules) { return JSON.stringify({type: "update", seq: seq, entry: entry, modules: modules}); }
      // A page's answer to an update it could not apply: the sequence it
      // failed on, or -1 for any other message.
      function opal_assets_failed_seq(data) {
        var msg;
        try { msg = JSON.parse(data); } catch (err) { return -1; }
        if (msg.type !== "failed") { return -1; }
        return msg.seq;
      }
      // The reason of the reload it gets back, built in JavaScript: a
      // Ruby interpolation spliced into a JavaScript string literal would
      // splice the variable's name, and a Ruby-built String would splice
      // as a box.
      function opal_assets_failed_reason(seq) { return "update " + seq + " failed"; }
    }

    def initialize(app, project_root: nil, map_request_prefix: nil, project_load_path: nil, runtime: true)
      @app = app
      @root = (project_root || Dir.pwd).to_s
      @prefix = map_request_prefix&.to_s
      @prefix = @prefix.sub(%r{/+\z}, '') if @prefix
      # the bundle carries Opal's runtime and boots the entry (the answer
      # is a script a browser can just run); runtime: false is for a page
      # that loads Opal itself and only wants the project's modules
      @runtime = runtime != false
      # String(...) around the Ruby-built path: it is a boxed String and
      # node's path API rejects non-primitives
      @load_paths = Array(project_load_path).map { |p| `String(#{File.join(@root, p)})` }
      # the gate is decided once: no whitelist means the whole project
      # root is white; with one, project files outside it are black
      @filter = whitelist_filter unless @load_paths.empty?
      @cache = {}
      # entries whose URL was refused (they name a file outside the
      # project): memoized so a crawler cannot make the middleware resolve
      # the same name forever
      @rejected = {}
      @development = (ENV['RACK_ENV'] || 'production').to_s == 'development'
      # the live channel (dev only): the connected clients, the last good
      # build of every entry a page has asked for (entry -> {stamps,
      # modules}, what the next build is diffed against), the build error
      # each entry has already been reported for (a broken file reloads a
      # page once, not once per poll), the watches other dev middlewares
      # attach (Opal::HtmlReload), and the frame sequence number
      @live_clients = []
      @live_graphs = {}
      @live_reported = {}
      @live_watches = {}
      @live_seq = 0
      if @development
        Opal::Assets.live_channel = self
        Opal::Assets.pending_live_watches.each { |watcher, reason| watcher.attach(reason, self) }
      end
    end

    def call(env)
      request_method = env['REQUEST_METHOD']
      path = env['PATH_INFO']
      if @development
        # the live channel owns its WebSocket and its client script; the
        # script must be answered before the asset lookup, which would
        # otherwise read it as the requirable entry "__opal_live__/client"
        return live_upgrade(env) if !env['rack.upgrade?'].nil? && path == LIVE_PATH
        if (request_method == 'GET' || request_method == 'HEAD') && path == LIVE_CLIENT_PATH
          return live_client(env)
        end
      end
      if (request_method == 'GET' || request_method == 'HEAD') && path&.end_with?('.js')
        entry = asset_entry(path)
        return serve(env, entry) if entry && owns_entry?(entry)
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
      # a decoded %00 or any other control character names no file here
      return nil if `name.split('').some(function (c) { var code = c.charCodeAt(0); return code < 32 || code === 127; })`
      name
    end

    # Does this URL name one of OUR files? The Builder resolves a bare name
    # over the whole LOAD PATH, which is what a require needs but would let
    # a URL compile Opal's own tree (or a gem's) - so a name that resolves
    # to an existing file outside the project root goes back to the app. A
    # name that resolves to nothing stays ours: the build's "can't find
    # file" answer is the one a browser console reading a <script> tag
    # wants. The refusals are memoized (the check costs a resolve plus a
    # stat, and a crawler would otherwise pay it per request); a name the
    # project later gains is picked up when its first build caches it.
    def owns_entry?(entry)
      return false if @rejected[entry]
      return true if @cache[entry]
      owned = entry_in_project?(entry)
      unless owned
        # the memo is a cache, not a ledger: past the cap a refused name
        # simply pays the resolve again (a crawler with unique names cannot
        # grow it)
        @rejected[entry] = true if @rejected.size < REJECTED_MEMO_MAX
      end
      owned
    end

    def entry_in_project?(entry)
      # the resolution is the Builder's own (search paths, extensions,
      # stubs), with no graph built behind it
      found = ::Opal::Builder.new.expand_path(entry)
      return true if found.nil?
      return true unless `opal_assets_is_file(#{found})`
      `String(#{found}).startsWith(String(#{@root}) + "/")`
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

    def serve(env, entry)
      asset = @cache[entry]
      if asset.nil? || changed?(asset)
        asset = compile(entry)
        # A failed build is retried in dev (the source may be mid-edit);
        # production caches the answer along with the bytes - the sources
        # it compiled are the sources it keeps, so one broken entry cannot
        # make every later request pay the compile again.
        @cache[entry] = asset if !@development || !asset[:error]
        # a page asked for this entry: in dev its modules become
        # patchable (the live channel diffs the next build against these)
        watch_graph(entry, asset)
      end
      # If-None-Match: the current bytes answer 304 with no body and no
      # body headers (Rack's rule for a conditional answer). A failed
      # build carries no etag, so it never takes this path.
      return [304, not_modified_headers(asset), []] if !asset[:error] && matches_etag?(env, asset)
      # The gzip variant exists exactly in production mode (asset[:gz] is
      # a raw Buffer, a JS object with no Ruby methods: the mode decides,
      # never a .nil? send to it). Its part reaches the server as a
      # Buffer, bytes untouched. Vary goes with every production answer:
      # a cache must not hand the compressed bytes to a client that does
      # not ask for them.
      gzipped = !@development && !asset[:error] && accepts_gzip(env)
      body = gzipped ? asset[:gz] : asset[:source]
      length = gzipped ? `#{body}.length` : body.bytesize
      headers = {
        'content-type' => 'application/javascript; charset=utf-8',
        'cache-control' => @development ? 'no-cache' : 'public, max-age=3600',
        'content-length' => length.to_s,
      }
      headers['etag'] = asset[:etag] unless asset[:error]
      headers['vary'] = 'accept-encoding' unless @development
      if gzipped
        headers['content-encoding'] = 'gzip'
      end
      # a HEAD answer keeps the length headers and sends no body (Rack's
      # rule; the node server writes no body for HEAD either way)
      [(asset[:error] ? 500 : 200), headers, env['REQUEST_METHOD'] == 'HEAD' ? [] : [body]]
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
      # The answer is a script a browser can run: Opal's own entry is
      # built first (its runtime JavaScript splices verbatim) and carries
      # the boot line, so the runtime is up before anything asks for it.
      # `runtime: false` opts out, for a page that loads Opal itself.
      builder.build('opal', { requirable: true, load: true }) if @runtime
      # the entry as graph root: its require graph is bundled (build()
      # / build_str() mark an entry's requires as runtime, leaving them
      # to the browser's require table), and it is booted the same way,
      # after the runtime's own boot line
      builder.build_require(entry, { requirable: true, load: @runtime })
      source = builder.compiled_source(with_source_map: @development)
      unless @development
        # String() both ways: the Builder's answer can be a boxed Ruby
        # String (node's APIs and terser want the primitive) and terser's
        # answer is a JS primitive the length/etag reads below rely on
        source = `String(#{MINIFY}.minifyJsSync(String(#{source}), { minify: true }))`
        return { source: source, gz: gzip(source), etag: etag_for(source), stamps: source_stamps(builder.source_files) }
      end
      stamps = source_stamps(builder.source_files)
      # the live channel pushes the moved modules, so a dev entry keeps
      # them compiled apart as well (the name -> {path, source} map of the
      # Builder). Production answers one compressed blob: nothing to swap.
      { source: source, gz: nil, etag: etag_for(source), stamps: stamps, modules: builder.modules_map }
    rescue ::Exception => e
      # The failures (can't find file, a parse error, a refused require,
      # terser rejecting a bundle) are RAW JavaScript errors: they escape a
      # StandardError arm because Opal's rescue test fails on them, so this
      # one names ::Exception - while flow control keeps its way out. The
      # answer is JavaScript that throws, so a browser console shows the
      # message instead of a bare 500, and JSON.stringify quotes it (a
      # multi-line message would break a hand-built string). A failure
      # carries no etag: it is never a conditional answer, and serve
      # decides whether it is kept. It does carry the stamps of the sources
      # it did read, so the live channel knows when to build it again.
      raise if `Opal.is_a(#{e}, Opal.SystemExit) || Opal.is_a(#{e}, Opal.Interrupt)`
      msg = `JSON.stringify(String(#{e.message}))`
      files = []
      begin
        files = builder.source_files
        # a build that died before reading anything still watches the name
        # it could not find: creating the file is the change to retry on
        files = [builder.expand_path(entry)] if `#{files}.length === 0`
      rescue ::Exception
        files = []
      end
      { source: "throw new Error(#{msg});", gz: nil, etag: nil, error: true, error_message: e.message, stamps: source_stamps(files) }
    end

    # Does this client take gzip? The Accept-Encoding tokens are read,
    # not the header text: `gzip;q=0` refuses it, `*` accepts anything,
    # and a client that names no encoding at all (no header) gets the
    # plain bytes.
    def accepts_gzip(env)
      header = env['HTTP_ACCEPT_ENCODING']
      return false if header.nil?
      %x{
        var want = false;
        for (var token of String(#{header}).split(',')) {
          var parts = token.trim().split(';');
          var name = parts[0].toLowerCase();
          if (name !== 'gzip' && name !== '*') { continue; }
          var q = 1;
          for (var i = 1; i < parts.length; i++) {
            var m = /^\s*q\s*=\s*(\d*\.?\d+)\s*$/.exec(parts[i]);
            if (m) { q = parseFloat(m[1]); }
          }
          if (q > 0) { want = true; break; }
        }
      }
      `want`
    end

    # node's zlib through an x-string: the answer is a Buffer kept as
    # the cache's binary variant and handed to the server as-is
    # (http_res_write_chunk writes Buffers untouched); declare it in a
    # statement x-string and read the value back (an x-string cannot sit
    # in assignment position).
    def gzip(source)
      %x{ var gzbytes = require('zlib').gzipSync(Buffer.from(String(#{source}), "utf8")); }
      `gzbytes`
    end

    # Revalidation stamps: the graph's source files with their mtime,
    # taken at compile time. A missing or unreadable file stamps -1, which
    # no later stat matches either: the rebuild then answers the build's
    # own failure.
    def source_stamps(paths)
      `opal_assets_mtimes(#{paths})`
    end

    # Dev revalidation: stat the recorded graph and rebuild when any
    # source moved (or went away). Production never revalidates - the
    # bytes it cached are the bytes it serves.
    def changed?(asset)
      return false unless @development
      `opal_assets_changed(#{asset[:stamps]})`
    end

    # If-None-Match vs the asset's etag: `*` matches any current
    # representation, a candidate list matches when one entry equals the
    # etag, and a weak W/ prefix compares equal to the strong form.
    def matches_etag?(env, asset)
      header = env['HTTP_IF_NONE_MATCH']
      return false if header.nil?
      `opal_assets_inm(String(#{header}), String(#{asset[:etag]}))`
    end

    # A 304 answers the headers that let the client reuse its copy, and
    # nothing about a body: no content-type, no content-length, no
    # content-encoding.
    def not_modified_headers(asset)
      headers = {
        'cache-control' => @development ? 'no-cache' : 'public, max-age=3600',
        'etag' => asset[:etag],
      }
      headers['vary'] = 'accept-encoding' unless @development
      headers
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

    # -- the dev live channel ---------------------------------------------
    #
    # A page that includes LIVE_CLIENT_PATH opens a WebSocket back to the
    # server (the rack.upgrade surface Rack::Handler::Up gives the app).
    # The middleware keeps the connection, re-stats the graphs it has
    # served on an interval, and pushes only the modules whose compiled
    # source moved: the page re-registers and re-runs them in place. What
    # a page cannot patch in place - a graph that gained or lost a module,
    # a build that died, an update it reports it could not apply - answers
    # a reload frame instead, so the browser falls back to the whole
    # bundle through the normal asset path.

    # What the handler drives for an upgrade: it calls on_open/on_close
    # with the connection's PubSubClient (write/open?/close) and
    # on_message(client, data) for what the page sends back. The three
    # callbacks are procs so the channel can reach the middleware's
    # private seams.
    class LiveChannel
      def initialize(on_open, on_close, on_message)
        @on_open = on_open
        @on_close = on_close
        @on_message = on_message
      end

      def on_open(client)
        @on_open.call(client)
      end

      def on_close(client)
        @on_close.call(client)
      end

      def on_message(client, message)
        @on_message.call(client, message)
      end
    end

    # Claim the upgrade: env['rack.upgrade'] takes the handler and the
    # response is the iodine convention's [0, {}, []] (status < 300 with
    # a handler is what makes Rack::Handler::Up hand it the connection).
    def live_upgrade(env)
      env['rack.upgrade'] = LiveChannel.new(
        proc { |client| live_open(client) },
        proc { |client| live_close(client) },
        proc { |client, message| live_message(client, message) }
      )
      [0, {}, []]
    end

    def live_client(env)
      source = live_client_source
      headers = {
        'content-type' => 'application/javascript; charset=utf-8',
        'cache-control' => 'no-cache',
        'content-length' => source.bytesize.to_s,
      }
      [200, headers, env['REQUEST_METHOD'] == 'HEAD' ? [] : [source]]
    end

    # The client script, read from the stdlib tree the Builder already
    # resolves (the checkout's, or the unpacked payload of a standalone
    # exe). It is deliberately NOT built through the Builder: it is plain
    # JavaScript, and a build would wrap it in module machinery for nothing.
    def live_client_source
      return @live_client_source if @live_client_source
      ::Opal::Builder.new.paths.each do |root|
        file = File.join(root.to_s, 'opal', 'assets', 'live.js')
        begin
          return @live_client_source = File.read(file)
        rescue SystemCallError
          next
        end
      end
      raise "the live client script (opal/assets/live.js) is not on the load path"
    end

    def live_open(client)
      @live_clients.push(client) unless @live_clients.include?(client)
      # the hello frame tells the client the channel is up (and a client
      # written to ignore unknown types pays nothing for it)
      client.write '{"type":"hello"}'
      # the proc is named before the x-string: a block literal inside a
      # #{...} in a single-line backtick body mis-nests the braces
      tick = proc { live_tick }
      `opal_assets_live_start(#{LIVE_POLL_MS}, #{tick})`
    end

    def live_close(client)
      @live_clients.delete(client)
      `opal_assets_live_stop()` if @live_clients.empty?
    end

    def live_tick
      # a connection may have died without on_close reaching us: open? is
      # the authority, and the interval stops with the last client
      @live_clients = @live_clients.select { |client| client.open? }
      if @live_clients.empty?
        `opal_assets_live_stop()`
        return
      end
      # every entry a page has loaded gets its sources re-statted; the
      # watch record (not the response cache) is the base, because a
      # failed build is watched too and is never cached
      @live_graphs.each_pair do |entry, watched|
        live_check(entry, watched) if `opal_assets_changed(#{watched[:stamps]})`
      end
      # the watches other dev middlewares attached (Opal::HtmlReload):
      # a moved file has no module to swap, so every page reloads
      @live_watches.each_pair do |watch, reason|
        moved = false
        begin
          moved = watch.call
        rescue ::Exception
          # one watcher's problem must not silence the others
        end
        live_broadcast(`opal_assets_reload_frame(#{next_seq}, String(#{reason}))`) if moved
      end
    end

    # Attach a dev file watch from another middleware: the proc
    # re-checks its own files on this channel's poll and answers true
    # when one moved (and updates its own stamps, so one change answers
    # once); the poll then broadcasts the reload frame under the given
    # reason. Keyed by the proc, so two watchers (two HtmlReload
    # instances with different globs) both keep their own watch.
    def live_attach(reason, watch)
      @live_watches[watch] = reason
    end

    # Rebuild one watched entry and push what moved: same graph shape with
    # a module-level diff means the changed modules, in the order the
    # bundle loads them. A shape that changed (a require gained or dropped)
    # or a build that died cannot be patched in place - those pages
    # reload, and a failed build reloads once per distinct message so a
    # half-saved file cannot spin the browser.
    def live_check(entry, watched)
      fresh = compile(entry)
      if fresh[:error]
        message = fresh[:error_message]
        return if @live_reported[entry] == message
        @live_reported[entry] = message
        @cache.delete(entry)
        live_broadcast(`opal_assets_reload_frame(#{next_seq}, "build failed")`)
        return
      end
      @cache[entry] = fresh
      @live_reported.delete(entry)
      # false (not nil) is the swap helper's "the shape changed" answer, and
      # a graph whose last build failed has nothing to patch either
      moved = watched[:never_loaded] ? false : `opal_assets_swap(#{watched[:modules]}, #{fresh[:modules]})`
      if moved == false
        live_broadcast(`opal_assets_reload_frame(#{next_seq}, "graph changed")`)
      elsif `#{moved}.length > 0`
        seq = next_seq
        live_broadcast(`opal_assets_update_frame(#{seq}, entry, #{moved})`)
      end
      watch_graph(entry, fresh)
    end

    # The page's verdict on an update: it could not apply it (a module that
    # raised when re-run, pushed source it could not evaluate, no Opal
    # runtime to patch), so that one connection gets the reload frame - the
    # whole-bundle fallback, without spinning the pages that patched fine.
    def live_message(client, message)
      seq = `opal_assets_failed_seq(#{message})`
      return if seq == -1
      # the reason is built in JavaScript: a #{...} spliced into a JS
      # string literal would splice the variable's NAME, not its value
      live_send(client, `opal_assets_reload_frame(#{next_seq}, opal_assets_failed_reason(#{seq}))`)
    end

    def live_broadcast(frame)
      @live_clients.each { |client| live_send(client, frame) }
    end

    # a connection may have closed between the sweep and the write
    def live_send(client, frame)
      client.write frame if client.open?
    end

    def next_seq
      @live_seq += 1
    end

    # A dev build records what the next build is diffed against: the
    # stamps say when to rebuild, the compiled modules say what moved. A
    # failed build keeps the last good modules as that base (the page is
    # still running them, and the fix can be patched into it); only a
    # first build that fails has nothing to patch, and that page reloads
    # when the graph finally builds. (A file a later build stops using
    # keeps its old stamp: an edit to it can only ever cause one extra
    # reload, never a missed one.)
    def watch_graph(entry, asset)
      return unless @development
      unless asset[:error]
        @live_graphs[entry] = {stamps: asset[:stamps], modules: asset[:modules]}
        return
      end
      previous = @live_graphs[entry]
      # the stamps that decide when to build again: the failed build's own
      # sources merged over the last good graph's (a file only the broken
      # version requires is new, and the good graph's files are the ones a
      # fix is most likely to touch)
      if previous
        merged = `opal_assets_merge_stamps(#{previous[:stamps]}, #{asset[:stamps]})`
      else
        merged = `opal_assets_merge_stamps({}, #{asset[:stamps]})`
      end
      @live_graphs[entry] = {stamps: merged, modules: previous && previous[:modules], never_loaded: previous.nil?}
    end
  end
end
