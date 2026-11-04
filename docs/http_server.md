# `Net::HTTP::Server` and `Rack::Handler::Up`

The network server stack ported from the up! project: a generic
evented server API (`Net::HTTP::Server`, aliased `Net::HTTPServer`)
and a Rack 3 handler over it (`Rack::Handler::Up`). The transport is
the **platform seam** (`Opal.platform.http_server_*` and friends,
provided by the node driver) - the old pluggable `Backends` classes are
gone, the platform *is* the backend - and WebSocket support comes from
the **vendored `ws` package** under `stdlib/dependencies/ws/`: no npm
install, no `node_modules` hunt, the library travels inside every
bundle (its graph is linked in by the builder's `js_linker`;
`README_OPAL.md` beside the package documents the node guard).
Browsers cannot listen: there `Net::HTTP::Server.supported?` answers
false and `.new` raises `NotImplementedError`.

This file is the architecture and testing guide; the public API of both
the server and the `Net::HTTP::Client` - with the list of deliberate
deviations from the standard Ruby `net/http` - is in
[net_http.md](net_http.md).

## Layout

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
  net_http_server_smoke.rb             # layer 1 end-to-end smoke (client: Net::HTTP::Client)
  rack_handler_smoke.rb                # layer 2 end-to-end smoke (Lint-optional)
  ws_client_check.js                   # WebSocket echo+pubsub client (third-party `ws`, optional)
  rack_compat/                         # rack-gem compatibility audit kit
    syntax_check.sh                    # compiles every rack gem file with ./exe/ruby -c
    probe_rack_runtime.rb              # runtime surface probes
    RACK_COMPAT.md                     # findings of the rack-gem audit
```

The client (`require 'net/http'`) and the server
(`require 'net/http/server'`) are separate entries: a client-only
program never pulls in the server, and the server's `ws` graph joins
only where the server is required.

## Layer 1: the generic network server API (`Net::HTTP::Server`)

A high performance, evented HTTP/1.1, HTTP/2, HTTPS and WebSocket
server. There is deliberately no synchronous API (node.js has none)
and it does not attempt to mimic `TCPServer#accept`; the shape is
Ruby-ish (keyword arguments, blocks, IO-like objects) but evented:

```ruby
require 'net/http/server'

server = Net::HTTPServer.new(host: 'localhost', port: 3000)
server.on_request do |req, res|
  # req: request_method, path, query, headers (downcased String keys), body (StringIO|nil)
  res.status = 200
  res['content-type'] = 'text/plain'
  res.write 'hello world'   # buffered until #finish
  res.finish
end
server.on_ws do |req, res|
  res.upgrade(
    on_open:    ->(ws)         { ws.subscribe('news') },
    on_message: ->(ws, msg)    { ws.write(msg) },
    on_close:   ->(ws, code)   { },
    on_drain:   ->(ws)         { }   # write buffer drained
  )
end
server.start          # returns once the socket is open
Net::HTTPServer.publish('news', 'hello subscribers')
server.stop
```

Options: `host:`, `port:`, `scheme: 'http'|'https'|'http2'`,
`tls: {key_file:, cert_file:, ca_file:}`, `workers:` (node cluster,
`NotImplementedError` where the platform has no `process_fork`),
`logger:`. (The `backend:` keyword and the `Net::HTTPServer::Backends`
namespace were dropped: the platform seam is the backend.)

An `on_request` handler may be async (in an await-capable file it
returns a Promise): the core wraps the handler's result in
`Promise.resolve(...)`, finishes the response when the Promise settles
if the handler did not, and a rejected handler logs and answers 500.
Sync handlers behave exactly as before. The same wrapper covers
`upgrade` and the WebSocket `message`/`close`/`drain` dispatch, so a
handler error no longer escapes into node as an uncaught exception.

### Platform seam contract (the transport)

`Net::HTTP::Server` and its `Server::Backend` are plain Ruby against
these driver functions (node driver:
`opal/runtime/platforms/node_compatible.js`):

```
http_server_create / http_server_listen / http_server_close / http_server_port
http_server_on_request / http_server_on_upgrade       // the raw upgrade event:
                                                      // Backend completes the ws handshake
http_req_method / http_req_path / http_req_query / http_req_headers
http_res_write_status / http_res_write_chunk / http_res_end
ipc_send / ipc_on_cluster_message / ipc_on_worker_message
ipc_worker_send / ipc_worker_kill                     // cluster: process.send / workers
```

plus the existing `process_is_primary` / `process_is_worker` /
`process_fork`. Pubsub channels and the cluster relay are Ruby
(`Server::PubSub` in the core); the seam only moves frames. There is
no `ws_*` seam: the WebSocket handshake and framing run in
`server/backend.rb` against the vendored `ws` - the builder links the
package's whole require graph into the program, so the library never
has to be found at run time.

## Layer 2: the Rack handler (`Rack::Handler::Up`)

`require 'rack/handler/up'` registers the handler with
`Rackup::Handler` under the name `up` when rackup is available.
It implements Rack 3 semantics on top of `Net::HTTP::Server`:
env building into an Opal Hash (`rack.input` as StringIO), response
status/headers/body (`each`/`call`/`close`), error handling with the
logger, and the iodine-style `rack.upgrade` WebSocket/pubsub API
(on_open/on_message/on_drained/on_close with a `PubSubClient`) — same
as the original up!, except `rack.hijack` was already absent there.
Sync Rack apps work as they always did; an app that awaits answers a
Promise through the async-handler wrapper above.

## Differences from the original up implementations

- split into the core server (`net/http/server*`) and the Rack layer
  (`rack/handler/up`); neither leaks into the other, and the transport
  lives in the platform driver, not in a backend class
- response bodies are buffered and written on `#finish` (the original
  wrote inline in one pass); the status reason phrase is derived from
  the status code instead of always appending " OK"
- the server reads request bodies for any method that has a
  `content-length`/`transfer-encoding` header, not only POST
- non-string publish payloads are serialized in Ruby (`#to_json`)
  instead of `JSON.stringify` on Opal objects (which produced garbage)
- all strings crossing into native APIs are normalized to JS
  primitives (boxed Opal strings broke cluster IPC and node fs calls)
- the stack runs on the node platform seam plus the vendored `ws`;
  the original's uWebSockets.js backend is gone
- handler errors answer 500s instead of crashing the process

## Running the smoke tests

The smoke drivers run evented servers and self-drive HTTP/WS clients,
so they are plain scripts run through `exe/ruby` (which bundles the
whole stdlib - rebuild it with `node tasks/ruby.mjs` after changing
these files), not Minitest files: they stay out of the `test_*.rb`
glob so the batch Minitest runner never picks them up. They run from
the tree root with no setup - `ws` is vendored, and the smokes' HTTP
phase drives the server with `Net::HTTP::Client` itself:

```sh
node exe/ruby test/opal/net_http_server_smoke.rb   # 8 checks
node exe/ruby test/opal/rack_handler_smoke.rb      # 5 checks
```

`rack_handler_smoke.rb` wraps its HTTP phase in `Rack::Lint` when the
rack gem is installed and Lint can load; on today's tree Lint cannot
(its regex literals hit the gap documented in
`test/opal/rack_compat/RACK_COMPAT.md`), so the test reports that and
runs the checks unwrapped - it tightens itself once Lint loads.

Last results on this tree (2026-11-03): net smoke 8/8 (status 418,
POST+PUT bodies, query, headers, 404, WS echo + pubsub through the
vendored `ws`); rack handler smoke 5/5 (GET/POST/PUT echo/404, then
WS upgrade echo/pubsub); cluster `workers: 2` (controller + 2
workers, HTTP round-robin, pubsub delivered to a WS client);
rack-gem probe 32/45 with every failure mapped to the gap table.

One tree quirk the drivers work around: a script run through
`exe/ruby` gets an implicit `Kernel#exit` at the end of the program,
which would cut an evented server short; they swallow it (redefine
`exit`) and finish with `process.exit`. A built `exe/up` bundle must
be built without that appended exit.

## Follow-ups

- build `exe/up` from `lib/opal/exe/up.rb` (a task parallel to
  `tasks/ruby.mjs`, built without the appended program exit) and port
  its stage-2 `config.ru` compilation to the loader pattern
  (`Opal::Compiler.new(src).compile` + `Opal.platform.load_file` +
  `$LOAD_PATH` + `Gem.try_activate`) - as staged it still uses the old
  `Opal::Builder`
- drop `-stempfile` from the Minitest stubs in `tasks/testing/minitest.mjs`
  now that `stdlib/tempfile.rb` exists
- the tree-side patches proposed in `test/opal/rack_compat/RACK_COMPAT.md`
  (`Time.httpdate`/`rfc2822`, flag-merging `Regexp.union`,
  `URI::RFC3986_Parser#make_regexp`, the gap-10 regexp translation)
- HTTP/2 WebSocket upgrade and `rack.hijack` remain unsupported;
  consider a `Net::WebSocket#on(:event)` sugar API if review prefers
  it over the options hash
