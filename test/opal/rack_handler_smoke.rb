# backtick_javascript: true
# End-to-end smoke test for Rack::Handler::Up. The HTTP side runs the
# app behind Rack::Lint, so the env the handler builds and the
# responses it writes are checked against the rack spec - including
# both rack.hijack interfaces, driven over raw sockets; the
# WebSocket side exercises the rack.upgrade echo/pubsub API unwrapped
# (the upgrade convention answers with status 0, which Lint would
# rightly reject).
#
#   /path/to/opal/exe/ruby /path/to/opal/test/opal/rack_handler_smoke.rb
#
# The HTTP checks drive the handler with Net::HTTP::Client, the
# hijack checks a raw node:net client, and the WebSocket check uses
# node's own WebSocket client.

# running as a plain script appends an exit at the end of the program,
# which would cut the event loop short; finish with process.exit.
module Kernel
  def exit(code = 0)
  end
end

require 'rack/handler/up'
require 'net/http'

# Rack::Lint loaded once its Onigmo regexes translate (gap 10 is
# closed in the tree), so the spec checks normally run wrapped; the
# guard stays because an older or newer rack could still bring regexes
# this tree rejects, and the checks are then reported unwrapped.
LINT_OK = begin
  require 'rack/lint'
  true
rescue Exception => e
  puts "  note rack/lint can not load on this opal: #{e.class}: #{e.message.to_s[0, 90]}..."
  false
end

HTTP_PORT = 3117
WS_PORT   = 3118

$total = 0
$total_failed = 0

def check(name, ok)
  $total += 1
  if ok
    puts "  ok   #{name}"
  else
    $total_failed += 1
    puts "  FAIL #{name}"
  end
end

def finish
  puts "#{$total - $total_failed}/#{$total} checks passed"
  if $total_failed == 0
    puts 'RACK SMOKE OK'
    `process.exit(0)`
  else
    puts 'RACK SMOKE FAILED'
    `process.exit(1)`
  end
end

# -- the apps -----------------------------------------------------------

class HttpApp
  def self.call(env)
    if env['REQUEST_METHOD'] == 'GET' && env['PATH_INFO'] == '/'
      return text(200, 'pong')
    elsif (env['REQUEST_METHOD'] == 'POST' || env['REQUEST_METHOD'] == 'PUT') &&
          env['PATH_INFO'] == '/echo'
      io = env['rack.input']
      io.rewind if io.respond_to?(:rewind)
      return text(200, io ? io.read : '')
    elsif env['PATH_INFO'] == '/hijack'
      # rack.hijack: the app takes the whole connection, and its response
      # tuple is dropped by the server
      return text(500, 'no rack.hijack in env') unless env['rack.hijack']
      stream = env['rack.hijack'].call
      return text(500, 'rack.hijack answered no IO') unless stream.is_a?(IO)
      stream.write "RAW-PONG\n"
      stream.on_data do |raw|
        begin
          while (line = raw.gets)
            raw.write("RACK-ECHO:#{line}")
          end
        rescue Errno::EAGAIN
          nil # the next arrival runs this again
        end
        raw.close if raw.eof?
        nil
      end
      return [200, { 'content-length' => '0' }, []]
    elsif env['PATH_INFO'] == '/partial_hijack'
      # the response-header form: the server sends status and headers,
      # drops the tuple's body, and hands the stream to this callback
      return text(500, 'no rack.hijack? in env') unless env['rack.hijack?']
      return [200,
              { 'content-type' => 'text/plain',
                'rack.hijack' => proc { |raw| raw.write "STREAM-BODY\n" } },
              ['ignored body']]
    else
      return text(404, 'nope')
    end
  end

  def self.text(status, body)
    [status, { 'content-type' => 'text/plain', 'content-length' => body.bytesize.to_s }, [body]]
  end
end

module WSHandler
  class << self
    def on_open(client)
      client.subscribe('a_channel')
    end

    def on_message(client, data)
      client.write data
      client.publish('a_channel', "sent to a_channel: #{data}")
    end
  end
end

class WSApp
  def self.call(env)
    if env['rack.upgrade?'] == :websocket
      env['rack.upgrade'] = WSHandler
      return [0, {}, []]
    end
    [404, { 'content-type' => 'text/plain', 'content-length' => '4' }, ['nope']]
  end
end

# -- http checks, chained through the JS client's callbacks ------------
# each step: [what, method, path, body, assert-proc]; the assert sees
# $http_status / $http_body. retries cover the window between run()
# and the socket actually listening.

LINT_TAG = LINT_OK ? 'through Rack::Lint' : 'unlinted, rack/lint unavailable'

$http_steps = [
  ["GET 200 #{LINT_TAG}",
   'GET', '/', nil,
   proc { $http_status == 200 && $http_body == 'pong' }],
  ["POST echo body #{LINT_TAG}",
   'POST', '/echo', 'post-body',
   proc { $http_status == 200 && $http_body == 'post-body' }],
  ["PUT echo body #{LINT_TAG}",
   'PUT', '/echo', 'put-body',
   proc { $http_status == 200 && $http_body == 'put-body' }],
  ["unknown route 404 #{LINT_TAG}",
   'GET', '/nope', nil,
   proc { $http_status == 404 && $http_body == 'nope' }],
]

$http_retries = 8

def http_req(index)
  _what, method, path, body, _assert = $http_steps[index]
  # the retries cover the window between run() and the socket actually
  # listening
  Net::HTTP::Client.request(method: method, url: "http://127.0.0.1:#{HTTP_PORT}#{path}", body: body)
    .then {|res| on_http(index, res.code.to_i, res.body) }
    .fail {|e|
      if $http_retries > 0
        $http_retries -= 1
        `new Promise((resolve) => setTimeout(resolve, 250))`.then { http_req(index) }
      else
        on_http(index, 0, `String(e)`)
      end
    }
end

def on_http(index, status, body)
  _what, _method, _path, _body, assert = $http_steps[index]
  $http_status = status
  $http_body = body
  check(_what, !!assert.call)
  if index + 1 < $http_steps.length
    http_req(index + 1)
  else
    # the hijack visits run against the same still-running server
    hijack_check(0)
  end
end

# -- websocket check ----------------------------------------------------

def on_ws(info, ok)
  check("websocket echo + pubsub through the handler (#{info})", ok)
  Rack::Handler::Up.shutdown
  finish
end

def ws_check
  %x{
    const go = (tries) => {
      const ws = new WebSocket('ws://127.0.0.1:' + #{WS_PORT} + '/');
      let echo = false, pub = false, done = false;
      const fail = (msg) => {
        if (done) return; done = true;
        try { ws.close(); } catch (e) {}
        self.$on_ws(msg, false);
      };
      const step = () => {
        if (done) return;
        if (echo && pub) {
          done = true;
          try { ws.close(); } catch (e) {}
          self.$on_ws('echo: true, pubsub: true', true);
        }
      };
      ws.addEventListener('open', () => { ws.send('client-check'); });
      ws.addEventListener('message', (e) => {
        const m = String(e.data);
        if (m === 'client-check') { echo = true; }
        if (m === 'sent to a_channel: client-check') { pub = true; }
        step();
      });
      ws.addEventListener('error', (e) => {
        if (tries > 0) { setTimeout(() => go(tries - 1), 250); }
        else { fail(e.message || 'error'); }
      });
      ws.addEventListener('close', () => { if (!done && !(echo && pub)) fail('closed early'); });
      setTimeout(() => { fail('echo: ' + echo + ', pubsub: ' + pub); }, 4000);
    };
    go(8);
  }
end

# -- hijack checks ------------------------------------------------------

# A hijacked connection answers no HTTP response for the full form, so
# the fetch stack cannot drive these steps: the client speaks on a raw
# socket. Each step: [path, pieces that must be there, pieces that must
# not, what is being checked].
$raw_steps = [
  ['/hijack', ['RAW-PONG', 'RACK-ECHO:raw-line'], ['HTTP/1.1'],
   'rack.hijack takes the connection over'],
  ['/partial_hijack', ['HTTP/1.1 200', 'content-type: text/plain', 'STREAM-BODY'], ['ignored body'],
   'rack.hijack response header (partial hijack)']
]

def raw_visit(port, path, &after)
  callback = proc { |data| after.call(data) }
  %x{
    (() => { var p = #{port}, url = String(#{path}); return new Promise((resolve) => { const net = require('node:net'); const CRLF = String.fromCharCode(13, 10); const sock = net.connect(p, '127.0.0.1', () => { sock.write('GET ' + url + ' HTTP/1.1' + CRLF + 'Host: x' + CRLF + CRLF); }); let data = ''; sock.on('data', (d) => { data += d; }); sock.on('error', () => resolve(data)); sock.on('close', () => resolve(data)); setTimeout(() => { if (sock.writable) sock.write('raw-line' + String.fromCharCode(10)); }, 250); setTimeout(() => { sock.destroy(); resolve(data); }, 900); }); })()
      .then((data) => { #{callback}.$call(data); });
  }
end

def hijack_check(index)
  path, must, must_not, name = $raw_steps[index]
  raw_visit(HTTP_PORT, path) do |data|
    ok = must.all? { |piece| data.include?(piece) } &&
      must_not.none? { |piece| data.include?(piece) }
    check("#{name} #{LINT_TAG}", ok)
    if index + 1 < $raw_steps.length
      hijack_check(index + 1)
    else
      after_hijack
    end
  end
end

# -- phases -------------------------------------------------------------

# When Lint can load it turns any spec violation into a LintError,
# which the handler logs and answers with 500, so a failed check here
# means rack found the handler's env or responses non-compliant; the
# lint report is in the log.
Rack::Handler::Up.run(
  LINT_OK ? Rack::Lint.new(HttpApp) : HttpApp,
  Host: '127.0.0.1', Port: HTTP_PORT
)
http_req(0)

def after_hijack
  Rack::Handler::Up.shutdown
  # phase 3: the upgrade API, unwrapped
  Rack::Handler::Up.run(WSApp, Host: '127.0.0.1', Port: WS_PORT)
  ws_check
end

%x{
  setTimeout(() => {
    console.log('RACK SMOKE TIMEOUT');
    process.exit(2);
  }, 30000);
}
