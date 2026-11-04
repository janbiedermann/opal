# The `up` example app

A one-file Rack application (`config.ru`) served by the `up` command:
the Net::HTTPServer stack with the `Rack::Handler::Up` handler and the
iodine-style `rack.upgrade` WebSocket API.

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

## Probes

```sh
curl http://127.0.0.1:9292/                        # the index line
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
