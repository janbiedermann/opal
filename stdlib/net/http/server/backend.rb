# backtick_javascript: true
# helpers: platform

# The server's transport half: the Ruby side of the platform seam
# (Opal.platform.http_server_* etc, see opal/runtime/platforms), and the
# WebSocket protocol against the vendored ws library
# (stdlib/dependencies/ws), which this
# layer drives: handleUpgrade for the handshake, send/close for frames.
# The platform only surfaces the raw upgrade event; everything WebSocket
# is here.
#
# The vendored library is a plain npm package (its module top level is
# node builtins all the way down): stdlib requires its index.js under
# OPAL_PLATFORM, and the guard inside index.js (README_OPAL.md beside
# the package) keeps the spliced body inert in browser loads.
#
# The pubsub channels (WebSocket#subscribe and Server#publish) are a
# Ruby map of channel -> the Net::HTTP::Server::WebSocket connections
# subscribed, so cluster relay and publishing are Ruby code and the seam
# only carries frames.

require 'stringio'

if OPAL_PLATFORM == "node"
  require "dependencies/ws/index.js"
end

module Net
  module HTTP
    class Server
      class Backend
        def initialize(server)
          @server = server
          @http_server = nil
          @ws_server = nil
          @ws_library = nil
          # channel name -> Array of Ruby WebSocket connections
          @channels = {}
        end

        # -- listen and close ---------------------------------------------

        # The vendored ws (stdlib/dependencies/ws, README_OPAL.md beside
        # it): the guarded require at the top of this file makes the
        # builder link the whole package graph (js_linker), and the entry's
        # module.exports is published as Opal.esm["dependencies/ws/index.js"]
        # - the same object read here. The NotImplementedError answers the
        # state where the entry body never ran (the platform guard failed:
        # a browser-shaped Opal); no browser ever reaches this point,
        # listen only exists where the node seam does.
        def ws_library
          return @ws_library if @ws_library
          exports = `Opal.esm && Opal.esm["dependencies/ws/index.js"] && Opal.esm["dependencies/ws/index.js"].WebSocketServer ? Opal.esm["dependencies/ws/index.js"] : nil`
          if exports.nil?
            raise NotImplementedError, 'the vendored WebSocket library needs the node platform'
          end
          @ws_library = exports
        end

        def listen(host, port, scheme, tls, callback = nil)
          tls ||= {}
          ws_lib = ws_library
          handle = `$platform.http_server_create({
            scheme: #{scheme},
            key_file: #{tls[:key_file]},
            cert_file: #{tls[:cert_file]},
            ca_file: #{tls[:ca_file]},
          })`
          `$platform.http_server_on_request(#{handle}, #{callback_request})`
          `$platform.http_server_on_upgrade(#{handle}, #{callback_upgrade})`
          # noServer: the Ruby server core decides which upgrades to accept
          @ws_server = `new (#{ws_lib}.WebSocketServer)({noServer: true})`
          @http_server = handle
          `$platform.http_server_listen(#{handle}, #{host}, #{port}, #{callback})`
          handle
        end

        def close(handle)
          `$platform.http_server_close(#{handle})`
          if @ws_server
            begin
              `#@ws_server.close()`
            rescue StandardError
              nil
            end
            @ws_server = nil
          end
          @channels = {}
          nil
        end

        # the port actually listening (an ephemeral one when 0 was asked)
        def listening_port(handle)
          port = `$platform.http_server_port(#{handle})`
          port.nil? ? nil : port
        end

        # -- request primitives -------------------------------------------

        def request_method(raw)
          `$platform.http_req_method(raw)`
        end

        def request_path(raw)
          `$platform.http_req_path(raw)`
        end

        def request_query(raw)
          `$platform.http_req_query(raw)`
        end

        # the seam answers JavaScript pairs; the Ruby API is a Hash with
        # lower-case names (Rack-style upcasing happens in the Rack layer)
        def request_headers(raw)
          pairs = `$platform.http_req_headers(raw)`
          headers = {}
          `pairs`.each { |pair| headers[pair[0]] = pair[1] }
          headers
        end

        # -- response primitives ------------------------------------------

        def write_status(status, headers, raw)
          pairs = headers.map { |name, value| [name, value] }
          `$platform.http_res_write_status(#{raw}, #{status}, #{pairs})`
          nil
        end

        def write_chunk(chunk, raw)
          `$platform.http_res_write_chunk(#{raw}, #{chunk})`
          nil
        end

        def end_response(raw)
          `$platform.http_res_end(#{raw})`
          nil
        end

        # -- WebSocket primitives ------------------------------------------

        # the raw of a WebSocket is the vendored ws's socket object, so
        # these are plain calls on it - no platform knowledge here
        def ws_send(raw, data)
          `raw.send(typeof data === "object" && data.$$is_string ? data.toString() : data)`
          nil
        end

        def ws_close(raw, code)
          `code === nil || code === undefined ? raw.close() : raw.close(code)`
          nil
        end

        def ws_pending(raw)
          `raw.readyState > 1 ? -1 : (raw.bufferedAmount || 0)`
        end

        # -- hijack ----------------------------------------------------------

        # Rack's hijack, and the core's own Response#hijack: the
        # application takes the HTTP/1 connection over. The seam answers
        # the raw handle pair for it; the Hijack IO owns the socket from
        # then on. nil when there is no connection to hand over.
        # +send_headers+ is the partial (response header) form: the status
        # and headers go out through node before the hand-over.
        def hijack(raw, send_headers: false)
          pair = `$platform.http_res_hijack ? $platform.http_res_hijack(#{raw}, #{send_headers}) : nil`
          # the pair is a plain JavaScript object, so the guard is one too
          return nil unless `pair`
          Hijack.new(self, pair)
        end

        # Whether this server can hand a connection over at all: an
        # HTTP/2 response is a stream over a shared connection, so it has
        # no raw connection, and a platform whose driver has no hijack
        # seam has none either.
        def hijackable?
          @server.scheme != 'http2' &&
            `typeof($platform.http_res_hijack) === "function"`
        end

        # internal use: an application's on_data handler failed; the
        # event loop keeps running and the failure is only logged
        def hijack_error(error)
          @server.logger.error { "hijack handler raised #{error}" }
          nil
        end

        # -- pubsub ---------------------------------------------------------

        # called through WebSocket#subscribe/#unsubscribe; the Ruby
        # connection is what a publish hands frames to
        def subscribe(ws, channel)
          ((@channels[channel] ||= []) << ws)
          true
        end

        def unsubscribe(ws, channel)
          list = @channels[channel]
          return false unless list
          list.delete(ws)
          @channels.delete(channel) if list.empty?
          true
        end

        # a closed connection is out of every channel
        def forget(ws)
          @channels.each_value do |list|
            list.delete(ws)
          end
          @channels.reject! { |_channel, list| list.empty? }
          nil
        end

        # deliver to this process's subscribers
        def publish_local(channel, message)
          list = @channels[channel]
          return nil unless list
          list.dup.each do |ws|
            if ws.open?
              ws.write(message)
            else
              unsubscribe(ws, channel)
            end
          end
          nil
        end

        # -- upgrade --------------------------------------------------------

        def accept_upgrade(rb_req, rb_res, handles)
          %x{
            #@ws_server.handleUpgrade(rb_req.$raw(), handles.socket, handles.head, (ws) => {
              #@server.$handle_ws_open(ws, rb_res.$websocket_options(), rb_res.$websocket_block());
              ws.on('message', (message) => {
                if (ws.rb_ws) {
                  #@server.$handle_ws_message(ws.rb_ws, new TextDecoder().decode(message));
                }
              });
              ws.on('close', (code) => {
                if (ws.rb_ws) {
                  #@server.$handle_ws_close(ws.rb_ws, code);
                }
              });
              ws.on('drain', () => {
                if (ws.rb_ws) {
                  #@server.$handle_ws_drain(ws.rb_ws);
                }
              });
            });
          }
          nil
        end

        private

        # seam callbacks: called from JavaScript with the raw handles
        def callback_request
          @callback_request ||= proc do |raw_req, raw_res, body|
            handle_http_request(raw_req, raw_res, body)
          end
        end

        def callback_upgrade
          @callback_upgrade ||= proc do |raw_req, socket, head|
            handle_upgrade_request(raw_req, socket, head)
          end
        end

        # body is a String or nil; the StringIO is tagged binary: an HTTP
        # body is bytes, and Rack's input stream must answer ASCII-8BIT
        # external_encoding (Rack::Lint checks it).
        def handle_http_request(raw_req, raw_res, body)
          body = StringIO.new(body).binmode unless body.nil?
          request = Request.new(self, raw_req, body)
          response = Response.new(self, request, raw_res)
          @server.call_request(request, response)
        end

        def handle_upgrade_request(raw_req, socket, head)
          request = Request.new(self, raw_req, nil)
          response = Response.new(self, request, socket, upgrade: true)
          if @ws_server
            handles = `({socket: socket, head: head})`
            @server.call_upgrade(request, response, handles)
          else
            response.status = 426
            response.write 'Upgrade Required: no WebSocket support'
            response.finish
          end
        end
      end
    end
  end
end
