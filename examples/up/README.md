# The `up` example app

A one-file Rack application (`config.ru`) served by the `up` command:
the Net::HTTPServer stack with the `Rack::Handler::Up` handler and the
iodine-style `rack.upgrade` WebSocket API.

## Build the command

```sh
node tasks/up.mjs         # produces exe/up in this checkout
```

`exe/up` is a self-contained Node program - it compiles the config.ru
with its own toolchain and runs the app in its own runtime. The single
file build (`node tasks/up_exe.mjs`, needs Node.js 26 for the SEA
fuse) serves the same app with nothing but the file to carry.

## Run the app

rack is not vendored, so install the gem once; the command activates it:

```sh
gem install rack
cd examples/up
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
