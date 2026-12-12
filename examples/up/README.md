# The `up` example app

A one-file Rack application (`config.ru`) served by the `up` command:
the Net::HTTPServer stack with the `Rack::Handler::Up` handler, the
iodine-style `rack.upgrade` WebSocket API, and the `Opal::Assets`
middleware compiling the browser side on request.

## Build the commands

From the repository root:

```sh
npm run build
```

That builds every `exe/*` command, `exe/up` (the server program) and
`exe/bundler` included. `exe/up` is self-contained - it compiles the
config.ru with its own toolchain and runs the app in its own runtime;
`exe/up.exe`, the single-file build the same run produces, serves this
app with nothing but the file to carry.

## Install the gems and run the app

rack is not vendored, so the example carries a `Gemfile`; the
checkout's bundler installs it into the Opal gem directory that
`exe/up` activates gems from (a system `bundle` would not: it installs
for the system Ruby, where the command does not look):

```sh
cd examples/up
../../exe/bundler install
../../exe/up -p 9292      # or: ./../../exe/up.exe -p 9292
```

The server logs `Server is running on http://127.0.0.1:9292`.

## The assets middleware

The config.ru starts with `use Opal::Assets`: a `.js` request names a
requirable entry and the middleware compiles it and its whole require
graph on the spot — `/app.js` builds `app.rb` + `greeter.rb`
into one bundle, and the index page loads it with a `<script>` tag, so
the browser console prints Ruby's `puts`. No build step and no
generated files. `RACK_ENV=development` adds source maps and serves an
edited source on reload; the production default compresses (terser)
and gzips. The middleware, its options and its caching rules are the
assets section of `docs/net_http.md`.

```sh
curl http://127.0.0.1:9292/app.js | head -c 200   # compiled JavaScript
```

## Development mode (source maps + hot reload)

```sh
RACK_ENV=development ../../exe/up -p 9292
```

Development compiles with inline source maps, recompiles a changed
source on the next request, and adds the **live channel**: the index
page then also loads `/__opal_live__/client.js`, which opens a
WebSocket to the middleware. The middleware re-stats the graphs it has
served and, when a file moves, pushes only the module whose source
changed (`app.rb` unchanged, `greeter.rb` edited: just `greeter` is
sent). The page re-runs that module in place — no reload, the page
keeps its state — and replays `app.rb`'s top level, so the console
line changes while open `window.__opal_live` shows what the channel
has done. When a change cannot be patched in place — a require gained
or dropped, a build that fails, a module that raises when re-run — the
page gets a reload frame instead and takes the whole bundle. Edit
`greeter.rb` while the page is open to see the swap; break it (a
raise, a syntax error) to see the fallback. For an app that also
serves plain HTML files, add `use Opal::HtmlReload if (ENV['RACK_ENV']
|| 'production') != 'production'` below `use Opal::Assets`: editing an
`*.html` file then reloads the open pages too (the middleware watches
`**/*.html` under the project root on the same poll; it warns at boot
when loaded outside development, and raises if `Opal::Assets` is
missing). The channel is dev-only -
the middleware neither serves the client script nor claims the upgrade
in production.

## Probes

```sh
curl http://127.0.0.1:9292/                        # the index page (loads /app.js)
curl -d 'hello up' http://127.0.0.1:9292/echo      # POST /echo answers the body
```

The WebSocket side, with node's own client (node 22+):

```sh
node -e 'const ws = new WebSocket("ws://127.0.0.1:9292/");
ws.addEventListener("open", () => ws.send("ping"));
ws.addEventListener("message", (e) => { console.log(e.data); process.exit(0); });'
```

prints `echo: ping`. See `docs/net_http.md` for the whole server and
handler API, including pubsub channels and `workers:`.
