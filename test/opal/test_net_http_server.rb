# frozen_string_literal: true
# backtick_javascript: true
# await: *await*

# The Net::HTTP::Server core over the platform seam, driven by the
# Net::HTTP::Client - both new stacks, one process. The server is a node
# capability (a browser cannot listen), so every example skips on the
# browser runners; port: 0 asks the platform for an ephemeral port, so
# the file never collides with the fixture server on 4567.

require "test/unit"
require "await"
require "stringio"
require "logger"
require "net/http"
require "net/http/server"

class TestNetHttpServer < Test::Unit::TestCase
  def setup
    skip "this platform has no HTTP server" unless Net::HTTP::Server.supported?
    @log = StringIO.new
    @hijack_events = []
    @server = Net::HTTPServer.new(host: "127.0.0.1", port: 0, logger: Logger.new(@log))
    wire(@server)
    start_listening(@server).await
    @base = "http://127.0.0.1:#{@server.listening_port}"
  end

  def teardown
    @server&.stop
  end

  # -- wiring ------------------------------------------------------------

  def wire(server)
    app = server
    server.on_request do |req, res|
      # the case is the handler's last expression, so its value is what
      # the server sees: sync branches answer the finished Response, the
      # async ones the Promise they resolve when ready
      case req.path
      when "/echo"
        res["x-method"] = req.request_method
        res["x-path"] = req.path
        res.write(req.body ? req.body.read : "")
        res.finish
      when "/query"
        res.write(req.query)
        res.finish
      when "/headers"
        res.write(req.headers["x-test"] || "-")
        res.finish
      when "/status"
        res.status = 418
        res["x-teapot"] = "yes"
        res.write "teapot"
        res.finish
      when "/async"
        # an async handler: it answers a Promise and finishes the
        # response when the timer fires, not when the handler returns
        sleep(0.05).then do
          res.write "late"
          res.finish
        end
      when "/boom"
        raise "handler boom"
      when "/reject"
        PromiseV2.reject("promise boom")
      when "/late_boom"
        sleep(0.02).then { raise "late boom" }
      when "/hijack"
        io = res.hijack
        @hijack_events << "io=#{io.is_a?(IO)} open=#{io.open?} closed=#{io.closed?} " \
          "hijacked=#{res.hijacked?} finished=#{res.finished?}"
        begin
          io.readpartial(1)
          @hijack_events << "readpartial-answer"
        rescue Errno::EAGAIN => e
          @hijack_events << "eagain=#{e.is_a?(IO::WaitReadable)}"
        end
        io.write "RAW-PROTOCOL hi\r\n"
        io.on_data do |stream|
          begin
            while (line = stream.gets)
              @hijack_events << "gets=#{line.inspect}"
              stream.write("ECHO:#{line}")
            end
          rescue Errno::EAGAIN
            nil # nothing complete buffered: the next arrival runs this again
          end
          stream.close if stream.eof?
          nil
        end
      when "/partial"
        res.status = 200
        res["x-hijacked"] = "yes"
        answered = res.partial_hijack do |io|
          @hijack_events << "partial_io=#{io.is_a?(IO)} hijacked=#{res.hijacked?}"
          io.write "AFTER-HEADERS\n"
        end
        @hijack_events << "partial_answered=#{answered}"
      else
        res.status = 404
        res.write "not found"
        res.finish
      end
    end
    server.on_ws do |req, res|
      res.upgrade(
        on_open: lambda {|ws| ws.subscribe("news") },
        on_message: lambda {|ws, message|
          if message == "state"
            ws.write("open=#{ws.open?} pending=#{ws.pending}")
          else
            ws.write("echo:#{message}")
            app.publish("news", "pub:#{message}") if message == "pub"
          end
        }
      )
    end
  end

  def start_listening(server)
    ready = PromiseV2.allocate
    server.start { ready.resolve }
    ready.await
    server
  end

  # -- request primitives and buffered responses --------------------------

  def test_get_text_body
    response = Net::HTTP::Client.get("#{@base}/echo").await
    assert_equal Net::HTTPOK, response.class
    assert_equal "", response.body
    assert_equal "GET", response["x-method"]
    assert_equal "/echo", response["x-path"]
  end

  def test_post_body_reaches_the_handler
    response = Net::HTTP::Client.post("#{@base}/echo", "post-body").await
    assert_equal "post-body", response.body
    assert_equal "POST", response["x-method"]
  end

  def test_query_string_split_from_path
    response = Net::HTTP::Client.get("#{@base}/query?x=1&y=2").await
    assert_equal "x=1&y=2", response.body
  end

  def test_request_headers_reach_the_handler
    response = Net::HTTP::Client.get("#{@base}/headers", headers: { "X-Test" => "seen" }).await
    assert_equal "seen", response.body
  end

  def test_status_and_response_headers
    response = Net::HTTP::Client.get("#{@base}/status").await
    assert_equal "418", response.code
    assert_equal "yes", response["x-teapot"]
    assert_equal "teapot", response.body
  end

  def test_unknown_route
    response = Net::HTTP::Client.get("#{@base}/nope").await
    assert_equal Net::HTTPNotFound, response.class
    assert_equal "not found", response.body
  end

  # -- async handlers -------------------------------------------------------

  def test_async_handler_finishes_when_ready
    response = Net::HTTP::Client.get("#{@base}/async").await
    assert_equal Net::HTTPOK, response.class
    assert_equal "late", response.body
  end

  def test_sync_handler_error_answers_500
    response = Net::HTTP::Client.get("#{@base}/boom").await
    assert_equal Net::HTTPInternalServerError, response.class
    assert_equal "Internal Server Error", response.body
    assert_match(/handler boom/, @log.string)
  end

  def test_rejected_handler_promise_answers_500
    response = Net::HTTP::Client.get("#{@base}/reject").await
    assert_equal Net::HTTPInternalServerError, response.class
    assert_match(/promise boom/, @log.string)
  end

  def test_late_handler_error_answers_500
    response = Net::HTTP::Client.get("#{@base}/late_boom").await
    assert_equal Net::HTTPInternalServerError, response.class
    assert_match(/late boom/, @log.string)
  end

  # -- a server without handlers answers 501/426 ----------------------------

  def test_server_without_handlers
    bare = Net::HTTPServer.new(host: "127.0.0.1", port: 0, logger: Logger.new(StringIO.new))
    start_listening(bare).await
    begin
      response = Net::HTTP::Client.get("http://127.0.0.1:#{bare.listening_port}/anything").await
      assert_equal Net::HTTPNotImplemented, response.class
      assert_equal "Not Implemented", response.body

      # an upgrade request, raw on the wire: the client's fetch could
      # never send it (Connection and Upgrade are forbidden headers).
      # One-line backtick + IIFE: a multiline %x{} cannot sit in
      # assignment position (AGENTS trap).
      promise = `(() => { var port = #{bare.listening_port}; return new Promise((resolve) => { const net = require("node:net"); const sock = net.connect(port, "127.0.0.1", () => { var CRLF = String.fromCharCode(13, 10); sock.write("GET / HTTP/1.1" + CRLF + "Host: x" + CRLF + "Upgrade: websocket" + CRLF + "Connection: Upgrade" + CRLF + CRLF); }); let data = ""; sock.on("data", (d) => { data += d; }); sock.on("close", () => resolve(data)); setTimeout(() => { sock.destroy(); resolve(data); }, 1000); }); })()`
      raw = promise.await
      assert_match(/HTTP\/1\.1 426/, raw)
      assert_match(/Upgrade Required/, raw)
    ensure
      bare.stop
    end
  end

  # -- WebSockets through the vendored ws ------------------------------------

  # connects with node's own WebSocket client, sends each message, and
  # answers the Promise of everything received (as Strings). The port
  # parameter must not be named port: the IIFE's own `var port` shadows it
  # (var hoisting), and the URL would read "...:undefined/".
  def ws_exchange(messages, ws_port = @server.listening_port)
    promise = `(() => { var port = #{ws_port}; var sends = #{messages}; return new Promise((resolve) => { const ws = new WebSocket("ws://127.0.0.1:" + port + "/"); const got = []; ws.addEventListener("open", () => { sends.forEach((m) => ws.send(m)); }); ws.addEventListener("message", (e) => { got.push(String(e.data)); }); ws.addEventListener("error", () => { got.push("ws-error"); }); setTimeout(() => { try { ws.close(); } catch (e) {} resolve(got); }, 600); }); })()`
    promise.await
  end

  def port
    @server.listening_port
  end

  def test_websocket_echo
    got = ws_exchange(["hello"]).await
    assert_equal ["echo:hello"], got
  end

  def test_websocket_pubsub_channel
    got = ws_exchange(["pub"]).await
    assert_equal ["echo:pub", "pub:pub"], got.sort
  end

  def test_websocket_state_open_and_pending
    got = ws_exchange(["state"]).await
    assert_equal ["open=true pending=0"], got
  end

  def test_server_side_publish_reaches_the_subscriber
    pusher = proc { Net::HTTPServer.publish("news", "pushed") }
    promise = `(() => { var push = #{pusher}; return new Promise((resolve) => { const ws = new WebSocket("ws://127.0.0.1:" + #{port} + "/"); const got = []; ws.addEventListener("open", () => { setTimeout(() => { push(); }, 200); }); ws.addEventListener("message", (e) => { got.push(String(e.data)); }); setTimeout(() => { try { ws.close(); } catch (e) {} resolve(got); }, 700); }); })()`
    got = promise.await
    assert_equal ["pushed"], got
  end

  # -- the WebSocket#on sugar API ---------------------------------------------

  # the block of Response#upgrade runs with the connection before the
  # :open event, so ws.on(...) registers the handlers; the options hash
  # still works and its handlers run first
  def test_websocket_on_sugar_and_handler_order
    log = StringIO.new
    seen = []
    sugar = Net::HTTPServer.new(host: "127.0.0.1", port: 0, logger: Logger.new(log))
    sugar.on_ws do |req, res|
      assert_equal "GET", req.request_method
      res.upgrade({ on_open: ->(_ws) { seen << 'options-open' } }) do |ws|
        ws.on(:open) { |_ws| seen << "open=#{_ws.open?}" }
        ws.on(:message) { |_ws, message| seen << "seen:#{message}" }
        ws.on(:message) { |_ws, message| ws.write("sugar:#{message}") }
        ws.on(:close) { |_ws, code| seen << "close:#{code}" }
      end
    end
    start_listening(sugar).await
    begin
      got = ws_exchange(["ping"], sugar.listening_port).await
      assert_equal ["sugar:ping"], got
      # the client's close frame needs a moment to arrive
      sleep(0.2).await
      assert_equal ["options-open", "open=true", "seen:ping", "close:1005"], seen
    ensure
      sugar.stop
    end
  end

  def test_websocket_on_rejects_an_unknown_event
    ws = Net::HTTP::Server::WebSocket.new(nil, nil)
    error = assert_raises(ArgumentError) { ws.on(:bogus) {} }
    assert_match(/unknown WebSocket event/, error.message)
    assert_equal ws, ws.on(:drain) {}
  end

  # -- hijack: the application takes the HTTP/1 connection over -------------

  # a raw socket visit (the client the fetch stack could never be): the
  # request goes out, then +extra+ as raw bytes, and the answer is every
  # byte the client saw. The JavaScript locals must not be named like the
  # Ruby ones - var hoisting would shadow them inside the IIFE.
  def raw_visit(path, extra = "hello-raw\n")
    promise = `(() => { var p = #{port}, url = String(#{path}), payload = String(#{extra}); return new Promise((resolve) => { const net = require("node:net"); const CRLF = String.fromCharCode(13, 10); const sock = net.connect(p, "127.0.0.1", () => { sock.write("GET " + url + " HTTP/1.1" + CRLF + "Host: x" + CRLF + CRLF); }); let data = ""; sock.on("data", (d) => { data += d; }); sock.on("close", () => resolve(data)); sock.on("end", () => resolve(data)); sock.on("error", () => resolve("client-error")); setTimeout(() => { if (sock.writable) sock.write(payload); }, 300); setTimeout(() => { sock.destroy(); resolve(data); }, 1200); }); })()`
    promise.await
  end

  def test_hijack_takes_the_connection_over
    seen = raw_visit("/hijack").await
    # the server spoke nothing but what the application wrote
    assert_equal "RAW-PROTOCOL hi\r\nECHO:hello-raw\n", seen
    refute_includes seen, "HTTP/1.1"
    assert_equal [
      "io=true open=true closed=false hijacked=true finished=true",
      "eagain=true",
      'gets="hello-raw\n"'
    ], @hijack_events
    refute_match(/ERROR/, @log.string)
  end

  def test_partial_hijack_sends_the_headers_first
    seen = raw_visit("/partial", "done\n").await
    assert_match(/HTTP\/1\.1 200/, seen)
    assert_match(/x-hijacked: yes/, seen)
    assert_match(/AFTER-HEADERS/, seen)
    assert_equal ["partial_io=true hijacked=true", "partial_answered=true"], @hijack_events
  end

  def test_hijack_is_offered_only_for_http1_connections
    skip "https needs a certificate" unless File.exist?("test/opal/fixtures/tls/server.crt")
    tls = { key_file: "test/opal/fixtures/tls/server.key", cert_file: "test/opal/fixtures/tls/server.crt" }
    plain = Net::HTTPServer.new(host: "127.0.0.1", port: 0, logger: Logger.new(StringIO.new))
    secure = Net::HTTPServer.new(host: "127.0.0.1", port: 0, scheme: "http2", tls: tls,
                                 logger: Logger.new(StringIO.new))
    assert_equal true, plain.backend.hijackable?
    # an HTTP/2 response is a stream over a shared connection: taking one
    # over would take the others' connection too
    assert_equal false, secure.backend.hijackable?
  end
end
