# Vendored `ws` (MIT) — the npm package, with one Opal guard

This is the `ws` WebSocket library (version 8.22.1, MIT — `LICENSE`,
`package.json`) exactly as npm ships it: `index.js`, `wrapper.mjs`,
`lib/`, `browser.js`. Regenerate by unpacking `ws@<version>` from the
npm registry into this directory (`npm pack ws` + untar the
`package/`), keeping `index.html` (see below).

## The guard (the one local edit)

`index.js` wraps its whole body in a platform check:

```js
if (typeof Opal === "object" && typeof Opal.platform === "object" && Opal.platform.name === "node") {
  ...the unmodified ws 8.22.1 index.js body...
}
```

Nothing else is touched: the package files are byte-identical to npm's
apart from that pair of lines.

## Why the guard is there

Stdlib Ruby code reaches this file through a Ruby
`require "dependencies/ws/index.js"`. Literal JS requires splice into
EVERY build regardless of which branch of a Ruby `if` a platform would
take (making the skip effective at build time is a separate pending
improvement), and the builder decides what to splice before the target
platform is known: the same compiled program is shipped to node and to
the browsers.

`index.js` has the `module.exports` marker, so the builder's `js_linker`
(see its header) links it as a CommonJS entry: the package's whole
require graph — `lib/*.js` — joins the program as lazily-evaluated
wrappers, and `index.js` itself becomes one of them. On a browser page
the entry wrapper runs, the guard fails, and the module evaluates to
nothing — the body's `__require(...)` calls never fire, so no `lib/`
module and no builtin access ever runs. A program that merely loads
`net/http/server` to answer `Net::HTTPServer.supported?` with `false`
therefore loads clean. On node the condition holds and the body runs
unmodified, and the graph links: node builtins (`require('crypto')`,
`require('node:http')`) resolve to `process.getBuiltinModule`, and the
optional natives `bufferutil`/`utf-8-validate` stay dynamic — ws calls
those inside `try { ... } catch`, so the miss is that package's own
answer.

The check is runtime (`Opal.platform.name`) rather than compile-time for
the reason above: one compiled program, two platform shapes.

## wrapper.mjs is not the entry

`wrapper.mjs` is npm's ESM entry point and imports `lib/*.js` directly —
it bypasses `index.js`'s guard. As an ES-module entry its import edges
would run at wrapper start (before any guard could cover them), so the
same treatment would have to sit one layer deeper — an identical
body-guard at the top of each `lib/*.js`. Until then `index.js` is the
entry, and it is the single place the graph gets pulled in.

## Who requires it

`net/http/server/backend.rb` carries the guarded require
(`if OPAL_PLATFORM == "node"`; `OPAL_PLATFORM` names the platform and is
set in `opal/runtime/platform_support.js`). The linker publishes the
entry's `module.exports` as `Opal.esm["dependencies/ws/index.js"]` —
the `WebSocket` class with `.WebSocketServer`, `.Receiver` etc. as
statics — and that is the object `Backend#ws_library` reads. Its
`WebSocketServer` check raises `NotImplementedError` when the entry body
never ran (the browser shape); no browser reaches that point anyway,
`listen` only exists where the node seam does.

## index.html

A manual browser smoke page: it loads `index.js` as a plain `<script>`.
With the guard the page loads clean (the module stays inert); without
it the very first line dies on `require`. Open it in a browser to
check a re-vendored package.
