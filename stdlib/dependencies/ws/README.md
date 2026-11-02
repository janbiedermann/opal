# Vendored `ws` — the WebSocket library of the stdlib server

`ws.cjs` is the `ws` WebSocket library (version 8.22.1, MIT — see
LICENSE), esbuild-bundled to one CommonJS file. `ws_source.rb` is that
same bundle as a Ruby string constant (`Net::HTTP::Server::Backend::
WS_SOURCE`), and it is what actually ships: `net/http/server/backend.rb`
runs the string through `new Function("require", "module", "exports",
src)` on the listen path — the OPAL_HTTP_TRANSPORT pattern
(`lib/opal/gems/http.cjs`).

Why a string and not a module (the js-yaml shape): the exe payloads and
the drill browser page embed every stdlib file, and a JS/M module is
*evaluated when the bundle loads* — while ws's module top level is node
builtins (`events`, `stream`, `buffer`, `zlib`...) all the way down, a
browser page loading such a module dies at load. A Ruby string is inert;
the code is evaluated only where it can run — the node-reachable server
layer's `listen`, where `require` answers `ws`'s builtins (node files,
the bundled exes, and single-file executables alike). The optional
native accelerators (`bufferutil`, `utf-8-validate`) stay dynamic
requires that miss harmlessly.

`ws.cjs` is the reference source (the payload walk does not pick up
`.cjs`); `ws_source.rb` is generated from it and committed.

Regenerate:

    node tasks/ws_vendor.mjs [version]

(which runs `npm install ws@<version> esbuild` in tmp/, bundles, and
rewrites ws.cjs, ws_source.rb and LICENSE).

The public names the Ruby layer reads: `WebSocketServer` (with
`noServer: true` + `handleUpgrade`) and `WebSocket`.
