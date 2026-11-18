# `Net::HTTP`: the async client and the evented server

Opal's HTTP stack borrows Ruby's `Net::HTTP` names and response shape but
not its execution model: **nothing blocks**. The client answers a Promise
for every request (the network is a JavaScript Promise on every platform,
and Opal has no threads to park on the way to it), and the server is an
evented listener rather than a `TCPServer` you accept from. That is why
this page exists: the standard Ruby `net/http` documentation describes a
synchronous, connection-oriented API that this library deliberately is
not.

Two entry points, deliberately separate:

| require | gets you |
|---|---|
| `require 'net/http'` | `Net::HTTP::Client` (async, fetch-based) and the `Net::HTTPXxx` response classes |
| `require 'net/http/server'` | `Net::HTTP::Server` / `Net::HTTPServer` (HTTP/1.1, HTTP/2, HTTPS, WebSocket) |

A client-only program never pulls in the server (or the vendored `ws`
WebSocket library), and `require 'net/http'` works in a browser page.
The Promise/`await` patterns this page assumes are in
[the async guide](async.html).

Platform capability at a glance:

| capability | Node.js | browsers | other platforms |
|---|---|---|---|
| `Net::HTTP::Client` | ✅ (`fetch`) | ✅ (`fetch`) | `available?` false without `fetch` |
| `Net::HTTP::Server` | ✅ | ❌ `supported?` false, `new` raises `NotImplementedError` | ❌ |
| cluster `workers:` | ✅ (node cluster) | ❌ | ❌ |

The stack's files:

```
stdlib/
  net/http.rb                          # entry: the client + the response family
  net/http/client.rb                   # Net::HTTP::Client (async, over platform.http_request)
  net/http/response.rb                 # Net::HTTPResponse + the status classes
  net/http/server.rb                   # Net::HTTP::Server - event flow, cluster, pubsub
  net/http/server/
    request.rb                         # Net::HTTP::Server::Request
    response.rb                        # Net::HTTP::Server::Response (buffered, #finish)
    web_socket.rb                      # Net::HTTP::Server::WebSocket
    backend.rb                         # the transport's Ruby half: drives the platform seam
  dependencies/ws/                     # the vendored npm package (+ README_OPAL.md)
  rack/handler/up.rb                   # Rack layer: Rack::Handler::Up + PubSubClient
  tempfile.rb                          # StringIO-backed Tempfile (rack needs it)
  cgi/escape.rb                        # feature alias to cgi/util
test/opal/
  test_net_http_client.rb              # async minitest over the client (nodejs, chrome, firefox)
  test_net_http_server.rb              # async minitest: server + client in one process (nodejs)
  net_http_server_smoke.rb             # end-to-end smoke run through exe/ruby
  rack_handler_smoke.rb                # Rack handler smoke run through exe/ruby (Lint-optional)
  ws_client_check.js                   # WebSocket client on third-party `ws` (optional interop)
  rack_compat/                         # rack-gem compatibility audit kit (RACK_COMPAT.md)
```

---

## The client

Every request method — class-level or instance-level, verb sugar or
`#request` — **answers a `PromiseV2`** (the JavaScript Promise, bridged;
see [Promises](promises.html)). It resolves to a `Net::HTTPXxx` response
or rejects with a `Net::HTTP::Error` subclass:

```ruby
require 'net/http'

# Promise style (the canonical one, works in any file):
Net::HTTP::Client.get("https://example.com/x.json")
  .then {|res| puts "#{res.code} #{res.body}" }
  .fail  {|err| puts "no: #{err.message}" }

# await style (in a file with `# await: __await__` or `# await: get, ...`
# magic comment, see async.md):
res = Net::HTTP::Client.get("https://example.com/x.json").await
puts res.value
```

### Making requests

```ruby
client = Net::HTTP::Client.new(timeout: 10_000, headers: { "user-agent" => "myapp" })

client.get(url,    headers: nil, timeout: nil, redirects: nil)
client.head(url,   headers: nil, timeout: nil, redirects: nil)
client.post(url,   body, headers: nil, timeout: nil, redirects: nil)
client.request(method: "GET", url:, headers: nil, body: nil,
               timeout: nil, redirects: nil)
```

The same four exist as class methods (`Net::HTTP::Client.get(...)`) that
run through a fresh client; per-instance defaults set in `new` (a
`timeout:`, default `headers:`) apply unless the call overrides them.

- `url:` is a **String URL** (pass `uri.to_s` for a `URI` object).
- `method:` is a String verb: `"GET"`, `"HEAD"`, `"PUT"`, `"DELETE"` —
  any verb fetch accepts; there are no `Post`/`Put` request classes
  (only `Net::HTTP::Get` and `Net::HTTP::Head`, see below).
- `headers:` is a Hash; names are lower-cased, and headers the transport
  owns itself (`connection`, `content-length`, `host`, `referer`, …) are
  silently dropped — see `FORBIDDEN_HEADERS`.
- `body:` is a String. **The bytes sent are the string's own bytes** — a
  BINARY String goes out one byte per character, text as its encoding's
  bytes; the transport never re-encodes it.
- `timeout:` is milliseconds; the default is `DEFAULT_TIMEOUT` (30 000)
  and the request is aborted when it expires.
- `redirects:` defaults to `:manual` — the redirect response (301/302/…)
  comes back for you to follow (or not) yourself. Pass `:follow` to let
  the transport follow. On **browsers** `:manual` in CORS mode answers an
  opaque redirect (status 0, no headers) — a browser-side consumer has
  to use `:follow`.
- The connection cache is the platform's (undici's / the browser's), not
  the client's: there is no session, and `close` is a documented no-op.

One batch, one Promise (the compact-index update fetches info after
names, and so on — sequential, since there are no Ruby threads and each
request may ask for the previous answer):

```ruby
Net::HTTP::Client.fetch_all([
  { url: "https://rubygems.org/api/v1/dependencies?gems=opal" },
  { url: "https://rubygems.org/versions.gz", method: "GET" },
]).then {|responses| responses.each {|res| puts res.code } }
```

Each element is the same keyword set `#request` takes (as a Hash,
`:method` defaults to `"GET"`); the Promise resolves to the responses in
request order, and rejects on the first failure.

### Errors

A rejected Promise carries a Ruby exception, never a JavaScript error:

- `Net::HTTP::Error` — the base (`StandardError`).
- `Net::HTTP::ConnectionError` — the request never completed (refused
  port, name that did not resolve); its message carries the transport
  cause, e.g. `TypeError: fetch failed (ECONNREFUSED)`.
- `Net::HTTP::TimeoutError` — aborted at the deadline (`timed out
  after 30000 ms`).

HTTP statuses are **not** errors: a 404 resolves to an
`HTTPNotFound`; call `#value` on it (or check the class) to raise.

```ruby
client.get(url).fail do |err|
  case err
  when Net::HTTP::TimeoutError    then retry_once
  when Net::HTTP::ConnectionError then give_up
  end
end
```

### Capability gate

`Net::HTTP::Client.available?` answers whether this platform's driver
offers the transport seam — the way to write code (and specs) that
skips network work instead of failing on platforms without `fetch`.
`enable_env_proxy` is called for you before each request; on Node.js it
sets `NODE_USE_ENV_PROXY=1` when `HTTP_PROXY`/`HTTPS_PROXY`/`NO_PROXY`
are in the environment, so the proxy variables work the way RubyGems
users expect.

### Response objects

The response family is upstream `net-http`'s — classes, names and
semantics — so code written against CRuby's `Net::HTTP` reads responses
unchanged (`stdlib/rubygems/vendored_net_http.rb` is just the
`Gem::Net = ::Net` alias for the ported gem code):

```ruby
case res
when Net::HTTPSuccess     then use(res.body)
when Net::HTTPNotModified then keep_the_cached_copy  # res.body is nil, on purpose
when Net::HTTPRedirection then follow(res["location"], res)
end
```

- `code` / `message` are Strings; `headers` is a Hash with **lower-case
  names**, and `res[name]` is case-insensitive on the way in. A header
  that appeared more than once is folded into one value, `"a, b"`.
- `body` is a **BINARY String, one character per byte** — the way
  `File.binread` answers, ready for `unpack`/`Zlib`/`Marshal`. Binary
  bodies are never decoded as text (`get_raw_string`, never
  `TextDecoder`). `read_body` answers the same body (it is fully
  buffered; there is no streaming `reading` state).
- The status classes' `body_permitted?` matches upstream: 1xx, 204, 205
  and 304 answer `body` → **nil** — upstream reads that nil as "keep
  the cached copy", and this library keeps that meaning.
- Unknown codes answer their range class (`HTTPSuccess`, …), anything
  outside the ranges `HTTPServerError`; `http_version` answers `"1.1"`;
  `uri` is an accessor the *caller* fills (the client does not set it);
  `value` answers the body for 2xx and raises `"code message"` otherwise.

Note `fetch` transparently decodes `Content-Encoding: gzip`; the
`Content-Encoding` header disappears with it. A `.gz` **URL** (RubyGems'
`versions.gz`) is ordinary bytes and still needs Ruby-side `Zlib.gunzip`
— that is body-level gzip, not the transport's.

### Request verbs

`Net::HTTP::Request` (+ the nested `Get` and `Head`) carry a path,
lower-cased headers and `basic_auth(user, password)`; the ported gem
code builds them and feeds them to the client:

```ruby
req = Net::HTTP::Get.new(uri.request_uri)
req["x-gemfile-source"] = uri.to_s
client.request(method: req.http_method_name, url: uri.to_s,
               headers: req.headers)
```

---

## The server

`require 'net/http/server'` provides `Net::HTTP::Server` (also aliased
`Net::HTTPServer`). It is a full HTTP/1.1, HTTP/2, HTTPS and WebSocket
listener driven by the platform seam — on Node.js only, by construction:
a browser cannot listen, so `Net::HTTP::Server.supported?` answers false
there and `new` raises `NotImplementedError`.

```ruby
require 'net/http/server'

server = Net::HTTPServer.new(host: 'localhost', port: 3000)

server.on_request do |req, res|
  res.status = 200
  res['content-type'] = 'text/plain'
  res.write "you asked for #{req.path}"   # buffered until #finish
  res.finish
end

server.on_ws do |req, res|
  res.upgrade(
    on_open:    ->(ws)       { ws.subscribe('news') },
    on_message: ->(ws, msg)  { ws.write(msg) },       # echo
    on_close:   ->(ws, code) { },
    on_drain:   ->(ws)       { },                     # write buffer drained
  )
end

server.start { puts "up on port #{server.listening_port}" }
Net::HTTPServer.publish('news', 'hello subscribers')
server.stop
```

### Construction

```ruby
Net::HTTP::Server.new(
  host: 'localhost', port: 3000,          # port: 0 -> ephemeral, see listening_port
  scheme: 'http',                          # 'http' | 'https' | 'http2'
  tls: { key_file:, cert_file:, ca_file: nil },  # required for https/http2
  workers: nil,                            # node cluster processes
  logger: nil,                             # defaults to Logger.new($stderr)
)
```

There is **no `backend:` argument**: the platform seam is the backend.

### Handlers

- `on_request { |req, res| … }` — every HTTP request. The handler must
  `res.finish` (the server finishes for you once the handler's work is
  done, see async below); with no handler registered every request is
  answered 501.
- `on_ws { |req, res| … }` — every `Upgrade: websocket` request. The
  handler decides whether to accept by calling `res.upgrade(options)`
  (or `res.upgrade { |ws| ws.on(…) }`, see below); without it, upgrades
  are answered 426.
- Handlers **may be async**: whatever the handler returns goes through
  `Promise.resolve`, so a handler that awaited something (in an
  await-capable file) finishes its response when the Promise settles —
  a slow `Net::HTTP::Client` fetch inside `on_request` is exactly the
  point. A handler that raises — synchronously or through a rejected
  Promise — is logged and answered **500** (or the socket dropped if
  headers already went out); it does not crash the process. The same
  wrapper covers upgrade and WebSocket event handlers, whose failures
  are only logged.

### Request (`Net::HTTP::Server::Request`)

Read-only view: `request_method`, `path`, `query`, `headers` (Hash,
**lower-cased** String names — Rack-style upcasing happens in the Rack
layer), `body` (a `StringIO` for any request that carries
`content-length`/`transfer-encoding`, `nil` otherwise) and `raw` (the
platform handle).

### Response (`Net::HTTP::Server::Response`)

- `status =` sets the code; `[]=` / `[]` set and read headers
  (lower-cased names); `headers` answers the Hash.
- `write(data)` buffers body chunks — **nothing goes on the wire until
  `finish`** (upstream's streaming `response.write` + `send_update` has
  no counterpart; the buffer is deliberate, it is what lets async
  handlers and error recovery still produce a clean response).
- `finish` sends status, headers and body and ends the response
  (idempotent; `finished?` reads it). Writing after finish raises.
- `upgrade(options = {}) { |ws| … }` — only inside `on_ws`; the options
  Hash carries `on_open`, `on_message`, `on_close`, `on_drain`
  callables. With a block, it runs with the new connection before the
  `:open` event fires, which is where `WebSocket#on` registers handlers
  (see below). `websocket?` says whether the upgrade was accepted.
- `hijackable?` / `hijack` / `partial_hijack { |io| … }` — take the
  connection over (see Hijack below).

### Hijack (`Net::HTTP::Server::Hijack`)

`res.hijack` hands the application the raw HTTP/1 connection — the
server writes **no** HTTP response for that request, and the
application's first byte is the wire's next byte. It answers a
`Net::HTTP::Server::Hijack`, an `IO` subclass, and `nil` when the
connection cannot be taken over (`hijackable?` answers the same
question: an HTTP/1 connection, not an upgrade, whose response has not
gone out yet — an HTTP/2 stream shares its connection, so there is
nothing to hand over there).

```ruby
server.on_request do |req, res|
  io = res.hijack
  io.write 'RAW-PROTOCOL hi'
  io.on_data { |s| s.write("ECHO:#{s.gets}") }   # the event-loop way
end
```

- **Writing** is immediate: `write`/`<<` hand the bytes to the socket,
  which queues them (so a write neither blocks nor loses data);
  `pending` answers what the socket has not sent, `flush` is a no-op,
  `close` ends the connection.
- **Reading** belongs to the event loop: bytes are buffered as the
  socket delivers them. `gets`/`readpartial`/`read` answer what has
  already arrived, and raise `Errno::EAGAIN` — which answers
  `IO::WaitReadable`, the marker modules a non-blocking read is rescued
  through — when nothing has yet; `eof?` and a `nil`/`EOFError` read end
  at the peer's close. No read ever blocks the server: an `on_data`
  handler is how a hijacked connection is driven.
- Reads and writes carry text (UTF-8 in both directions), since Opal
  strings hold characters rather than bytes.
- `partial_hijack { |io| … }` is the response-header form: status and
  headers go out first, the buffered body is dropped, and the block gets
  the same IO.

### WebSocket (`Net::HTTP::Server::WebSocket`)

Handed to every event handler alongside its data:

- `on(event, &handler)` — registers a handler for `:open`, `:message`,
  `:close` or `:drain` (the same arguments as the matching option of
  `#upgrade`, and an `on_<event>` key is accepted too). Several handlers
  per event are allowed and run in registration order, after the
  options-hash ones:

  ```ruby
  server.on_ws do |req, res|
    res.upgrade do |ws|
      ws.on(:open)    { |ws| ws.subscribe('news') }
      ws.on(:message) {|ws, msg| ws.write(msg) }   # echo
      ws.on(:close)   {|ws, code| }
    end
  end
  ```

  An unknown event raises `ArgumentError`.
- `write(data)` sends a String frame; `pending` answers the bytes
  waiting in the write buffer (`-1` once closed) — watch it before
  writing in a loop, and use `on_drain` to resume.
- `close(code = nil)`; `open?`.
- `subscribe(channel)` / `unsubscribe(channel)` — the server's pubsub.
  `Net::HTTPServer.publish(channel, message)` (class method, via
  `running_instance`, or on the instance) delivers to every subscribed
  connection on every worker; a non-String message is serialized with
  `#to_json`. In cluster mode the controller relays to all workers.

### Lifecycle

`start` returns once the socket is open (optional block runs then),
`listening?` and `listening_port` (the real port after `port: 0`)
report, `stop` closes the socket (and kills cluster workers).
`running_instance` names the last started server so code without a
reference can `publish`. `stoppable?` answers true (a CLI hook kept for
the original up! handler).

`workers: N` (N > 1) runs node's cluster: the primary becomes a
controller in the foreground relaying pubsub, the workers each listen.
It needs a platform with `process_fork` (node), otherwise it raises
`NotImplementedError`. HTTP/2 stays behind `scheme: 'http2'` (node, tls).

### Transport: the platform seam contract

The transport is not a pluggable backend class - the platform *is* the
backend. `Server::Backend` (Ruby) drives these driver functions,
provided on node by `opal/runtime/platforms/node_compatible.js` and
implemented by any platform that wants to listen:

```
http_server_create / http_server_listen / http_server_close / http_server_port
http_server_on_request / http_server_on_upgrade       // the raw upgrade event:
                                                      // Backend completes the ws handshake
http_req_method / http_req_path / http_req_query / http_req_headers
http_res_write_status / http_res_write_chunk / http_res_end
http_res_hijack                                     // rack.hijack: detach
                                                    // the connection, or nil for an HTTP/2 stream
ipc_send / ipc_on_cluster_message / ipc_on_worker_message
ipc_worker_send / ipc_worker_kill                     // cluster: process.send / workers
```

plus the existing `process_is_primary` / `process_is_worker` /
`process_fork`. The pubsub channels are a Ruby map of channel to the
subscribed `WebSocket` connections (in the `Backend`), so publishing
and the cluster relay are Ruby code and the seam only moves frames.
There is **no `ws_*` seam**: the WebSocket handshake and framing run in
`server/backend.rb` against the vendored `ws` package - the builder's
`js_linker` links that package's whole require graph into every
program that requires the server, so the library never has to be found
at run time, and the guard inside `ws/index.js` keeps the splice inert
in browser loads (see `stdlib/dependencies/ws/README_OPAL.md`).
Every string crossing into a native API is normalized to a JavaScript
primitive - boxed Opal strings broke cluster IPC and node fs calls.

The stack descends from the up! project's Ruby port; beyond the
platform-seam rework (the original's uWebSockets.js backend is gone)
the deliberate changes are few: response bodies are buffered and
written on `#finish` (the original wrote inline in one pass), and the
status reason phrase is derived from the status code instead of always
appending `" OK"`.

### The Rack layer (`Rack::Handler::Up`)

`require 'rack/handler/up'` provides a Rack 3 handler over this API,
registered with `Rackup::Handler` under the name `up` when rackup is
available. It builds the Rack env into an Opal Hash (`rack.input` as a
binary-mode StringIO on every request), reads the response
status/headers/body (`each`/`call`/`close`), routes handler errors
through the server logger, and offers the iodine-style
`rack.upgrade` WebSocket/pubsub API
(`on_open`/`on_message`/`on_drained`/`on_close` with a
`PubSubClient`) — the original up! surface. Both Rack hijack
interfaces work on an HTTP/1 server: `env['rack.hijack']` (full) and
`env['rack.hijack?']` with the `rack.hijack` response header
(partial), handing over a `Net::HTTP::Server::Hijack` (see Hijack
above); an HTTP/2 env offers neither, since a stream shares its
connection. Sync Rack apps behave as always; an app that returns a
Promise (an async app) finishes through the same handler wrapper.
rack itself is not vendored: the audit kit under
`test/opal/rack_compat/` records how the rack gem fares on this
transpiler.

### The `up` command

`npm run build-up` builds `exe/up` from `lib/opal/exe/up.rb` (`npm run
build-up-exe` the single-file `exe/up.exe`), in exe/ruby's bundle
shape: `opal`/`opal/full`/`thread`, the RubyGems port, `opal-parser`,
and the server stack (`net/http/server`, `rack/handler/up`) booted at
start, the whole stdlib requirable, and this program. The one
deliberate difference: no trailing `::Kernel.exit` — the listening
socket owns the process lifetime, and the command's own problem paths
call `exit` (status 4: a missing or broken config.ru, no `run` call, no
rack to answer it; an app that raises at its own boot gets the
runtime's backtrace report and status 1, as exe/ruby gives a failing
script). The config.ru is compiled in this process with the same
`await: require` poison exe/ruby gives its script, and the app's
requires answer from the bundle first, then through the RuntimeLoader
against `$LOAD_PATH` and `Gem.try_activate`. rack is not vendored, so a
config.ru's bare `run` resolves through the installed rack gem -
`exe/bundler install` with a `Gemfile` naming rack puts it where this
command's `Gem.try_activate` looks (see `examples/up/`):

```sh
cd /path/to/app
/path/to/opal/exe/bundler install
/path/to/opal/exe/up -p 9292
```

The command specs are the `up` suite (`spec/lib/up/up_exe.test.mjs`).

### Serving Opal assets: `Opal::Assets`

The stdlib carries a Rack middleware that compiles Ruby to JavaScript
*on request*, so a browser's `<script src="/app.js">` is served from
the project's own `.rb` files — no build step, no generated files on
disk (the ahead-of-time route stays
[static_applications.md](static_applications.html)):

```ruby
# config.ru
use Opal::Assets

run MyApplication
```

A `.js` GET/HEAD names a requirable entry (`/app.js` → `app` →
`app.rb`) and the middleware answers its whole require graph as one
compiled bundle; everything else reaches the app. The answer is a
script a browser can just run: Opal's own runtime rides along and the
entry is booted, so `<script src="/app.js">` is the whole page's
browser side. `runtime: false` leaves the runtime and the boot to the
page (a page that loads Opal itself gets only the project's modules).
Two more options reshape the URL/search mapping — `map_request_prefix:
"/assets"` (serve only under that prefix) and `project_load_path:
["lib"]` (the project side of the search is whitelisted to those paths:
any other file under the root — absolute requires, `../` escapes — is
black listed and fails the build). Opal's own load path stays valid in
both shapes, and the URL space is confined to the project root: a name
that resolves to a file outside it (`/set.js`, `/corelib/array.js`)
goes back to the app.

`RACK_ENV=development` compiles with an inline source map and
re-stats the graph on every request, so an edit is served on reload
(a broken edit answers 500 and the fix recovers without a restart);
the default production mode compresses with terser (no name mangling —
the runtime leans on its `$$` names), caches a gzip variant for clients
that accept it, and never recompiles. Both modes carry an `etag` and
answer `If-None-Match` with 304. A failed build answers JavaScript that
throws (`throw new Error("…")`), so the browser console shows the
builder's message instead of a bare 500.

Development also runs a **live channel**, so the page takes the change
without a reload:

```html
<script src="/app.js"></script>
<script src="/__opal_live__/client.js"></script> <!-- dev only -->
```

The client script (served verbatim at that URL, from the stdlib) opens
a WebSocket to `/__opal_live__` — the `rack.upgrade` surface of
`Rack::Handler::Up`, which the middleware claims for that one path.
Every 250 ms it re-stats the graphs it has served; when a source moved
it rebuilds the entry and pushes only what differs. An
`{"type":"update","seq":n,"entry":"app","modules":[{name, source}]}`
frame carries the compiled source of the modules that changed: the
page re-registers them, re-runs them, replays the entry's own top
level, and flushes `$stdout` (Opal buffers it and only drains at a
queue tail, and a WebSocket callback is outside any queue) — the page
patches itself, keeping its state. The `seq` number orders the frames,
so a page never acts on a stale one.

What cannot be patched in place falls back to the whole bundle: a
graph that gained or lost a module (its shape changed), a build that
now fails (reported once per distinct message, not once per poll), or
an update the page itself could not apply — a module that raises when
re-run, source that will not evaluate. The last case travels the other
way: the client sends `{"type":"failed","seq":n}` and the server
answers that one connection with a `{"type":"reload","seq":n}` frame,
leaving the pages that patched fine alone. One rebuild per detected
change, and the interval stops with the last connection. The channel
is development-only: in production the script URL is an ordinary
(unresolvable) asset name and the upgrade belongs to the app.
`examples/up/` shows the dev/production page split.

Plain HTML pages get the same treatment from a middleware of their
own: `use Opal::HtmlReload` attaches a file watch to the same live
poll. It re-globs the project's `**/*.html` on every tick (`html:`
takes globs, `project_root:` the base directory) and any move — edit,
creation, removal — broadcasts the reload frame: an HTML page has no
compiled module to swap, so the reload IS the answer. The channel is
development-only, so the honest config.ru guards the line:

```ruby
use Opal::Assets
use Opal::HtmlReload if (ENV['RACK_ENV'] || 'production') != 'production'
```

and nothing fails silently: loading `HtmlReload` under another
`RACK_ENV` warns once at boot that reloading is unavailable there,
and loading it in development without `Opal::Assets` raises at the
first request, naming the middleware and the client script it needs.
(The channel itself joins in either `use` order — Rack builds the
stack inside-out, and a watcher with no channel yet queues until a
dev Assets adopts it.)

`exe/up` boots `opal/assets` into its own bundle, so a config.ru's
`use Opal::Assets` needs no require (the config.ru's async `require`
poison would swallow one). A standalone `exe/up` — away from any
checkout — carries the sources it compiles against (opal/, stdlib/ and
its terser) in its payload, unpacked once per build next to the
compiled-code cache. The middleware specs are
`spec/lib/up/assets.test.mjs`; the example in `examples/up/` serves
`app.js` this way.

### Smoke tests

The end-to-end drivers run an evented server and self-drive HTTP/WS
clients, so they are plain scripts run through `exe/ruby` (which
bundles the whole stdlib - rebuild it with `npm run build-ruby` after
changing these files), not Minitest files: they stay out of the
`test_*.rb` glob so the batch Minitest runner never picks them up.
They run from the tree root with no setup - `ws` is vendored, and the
smokes' HTTP phase drives the server with `Net::HTTP::Client` itself:

```sh
node exe/ruby test/opal/net_http_server_smoke.rb   # 8 checks
node exe/ruby test/opal/rack_handler_smoke.rb      # 7 checks
```

`rack_handler_smoke.rb` wraps its HTTP phase in `Rack::Lint` when the
rack gem is installed and Lint can load — since the Onigmo regexp
passes landed, Lint loads (rack 3.0.9.1 and 3.2.7 both), so every HTTP
and hijack check there runs spec-checked.

One tree quirk the drivers work around: a script run through
`exe/ruby` gets an implicit `Kernel#exit` at the end of the program,
which would cut an evented server short; they swallow it (redefine
`exit`) and finish with `process.exit`. `exe/up`'s bundle simply omits
that appended exit (tasks/up/bundle.mjs).

---

## `open-uri` and `URI#read`

`open-uri` is built on the client, so its whole URI surface is async
too: `Kernel#open("http://…")` answers a Promise of the IO, and
`URI.parse(...).read` (wired by requiring `open-uri`) answers a Promise
of the body String. `Kernel#open` on a file name stays synchronous —
only the URI branch is a Promise. See the stdlib-async-surfaces section
of [async.md](async.html).

---

## What differs from standard Ruby's `net/http`

The response classes, header semantics and verb names above are
upstream's; the transport and lifecycle are not. Deliberate deviations:

1. **No blocking, no connection object.** There is no
   `Net::HTTP.start`, no session, no persistent connection to manage,
   and no thread to block — every call answers a Promise. `close` is a
   no-op because the connection cache belongs to the platform.
2. **Statuses resolve, transport fails.** Upstream raises
   `Net::OpenTimeout`/`Net::ReadTimeout`/`SystemCallError` families from
   a blocking call; here HTTP statuses always resolve, and only
   never-completed or timed-out requests reject, with
   `Net::HTTP::ConnectionError`/`Net::HTTP::TimeoutError`
   (`Net::HTTP::Error` base).
3. **One-shot requests, fully buffered bodies.** No `request` with a
   stream body, no `response.reading`/`read_body {|chunk| }` streaming;
   `fetch_all` is the batching surface.
4. **Redirects are manual by default** (`redirects: :manual`): the
   redirect response comes back for the caller to follow with its own
   security rules — that is how RubyGems/Bundler keep their logic —
   and browsers must use `:follow` (opaque redirects).
5. **Header hygiene:** every name lower-cased everywhere; a fixed
   forbidden-header list is dropped before sending (the fetch list);
   repeated response headers fold into one `"a, b"` value.
6. **Timeout is a deadline** (default 30 000 ms) enforced by the
   transport's `AbortController`, not Ruby `Timeout`.
7. **TLS/proxy configuration is the platform's**: no `ca_file:`/
   `verify_mode:` on the client (fetch/undici policy), and Node proxy
   support arrives via `enable_env_proxy`.
8. **Only two verbs as classes** (`Get`, `Head`); the rest are String
   methods on `#request`.
9. **The server is not `TCPServer`**: evented handlers, no `accept`,
   buffered responses, node-only, and `workers:` instead of forking
   yourself.
