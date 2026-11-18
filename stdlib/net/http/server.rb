# backtick_javascript: true
# helpers: platform

# Entry point and core of the generic Opal network server library.
#
#   require 'net/http/server'
#
# Provides Net::HTTPServer, an evented HTTP/1.1, HTTP/2 and HTTPS server
# with WebSocket support. The transport is the platform seam
# (Opal.platform.http_server_* and friends, provided by the node driver);
# where the platform has no listener, supported? answers false and new
# raises NotImplementedError - a browser cannot listen, like File on a
# browser. The WebSocket protocol runs here, in Ruby, against the
# vendored ws library (stdlib/dependencies/ws).
#
# Net::HTTPServer is a high performance, evented network server. It is
# not compatible with the blocking socket servers from Ruby's stdlib
# (TCPServer#accept and friends) because the event loop owns the socket:
#
#   server = Net::HTTPServer.new(host: 'localhost', port: 3000)
#   server.on_request do |req, res|
#     res.write 'hello world'
#     res.finish
#   end
#   server.on_ws do |req, res|
#     res.upgrade(on_message: ->(ws, message) { ws.write(message) })
#   end
#   server.start
#
# Handlers may be async: whatever the handler returns is taken through
# Promise.resolve, so a handler that awaited something (it returns a
# PromiseV2) finishes its response when it is ready. A handler that
# raises - synchronously or through a rejected Promise - is logged and
# answered a 500, it does not crash the process.

require 'logger'
require 'stringio'
require 'json'
require 'net/http/server/request'
require 'net/http/server/response'
require 'net/http/server/web_socket'
require 'net/http/server/hijack'
require 'net/http/server/backend'

module Net
  module HTTP
    class Server
      class << self
        # The last server started, so that code without a reference to the
        # instance can publish to WebSocket pubsub channels.
        attr_accessor :running_instance

        def publish(channel, message)
          raise 'no server instance running' unless running_instance
          running_instance.publish(channel, message)
        end

        # Whether this platform can run a server at all: the transport
        # seam is present (node answers yes; browsers and unknown
        # platforms no). Specs and CLI code ask this instead of rescuing
        # the NotImplementedError.
        def supported?
          `typeof($platform.http_server_create) === "function"`
        end

        # Hook for subclasses, kept for API compatibility with the
        # original up CLI. Always true here.
        def stoppable?
          true
        end
      end

      attr_reader :host, :port, :scheme, :logger

      # scheme: 'http', 'https' or 'http2' (http2 needs tls and a platform
      # whose seam provides it - today node)
      # tls:    { key_file:, cert_file:, ca_file: nil }
      # workers: number of cluster processes (node's cluster module)
      def initialize(host: 'localhost', port: 3000, scheme: 'http',
                     tls: nil, workers: nil, logger: nil)
        raise NotImplementedError,
          'this platform has no HTTP server (Net::HTTP::Server.supported? is false)' unless self.class.supported?
        @scheme = scheme || 'http'
        raise "unsupported scheme #{@scheme}" unless %w[http https http2].include?(@scheme)
        @host   = host || 'localhost'
        @port   = port&.to_i || 3000
        @tls    = tls
        if (@scheme == 'https' || @scheme == 'http2') &&
            (@tls.nil? || @tls[:key_file].nil? || @tls[:cert_file].nil?)
          raise 'for https and http2, tls: {key_file:, cert_file:} must be given'
        end
        @workers = workers
        @logger  = logger || Logger.new($stderr)
        @backend = Backend.new(self)
        @server_handle = nil
        @on_request = nil
        @on_ws      = nil
        @listening  = false
        @worker     = false
        @cluster_members = nil
      end

      # Register the request handler, called for every HTTP request with
      # (request, response). The handler must finish the response; it may
      # be async (return a PromiseV2), the response then finishes when the
      # handler's Promise resolves.
      def on_request(&handler)
        @on_request = handler
        self
      end

      # Register the WebSocket upgrade handler, called for every upgrade
      # request with (request, response). The handler decides whether to
      # upgrade by calling response#upgrade. Async handlers go through
      # the same Promise.resolve wrapper as request handlers.
      def on_ws(&handler)
        @on_ws = handler
        self
      end

      # Start listening. Returns once the socket is open; the optional
      # block runs when the server listens. In cluster mode, worker
      # processes return from start and the controller process keeps
      # running in the foreground.
      def start(&on_listening)
        raise 'already running' if @listening
        self.class.running_instance = self
        if @workers && @workers > 1
          unless `typeof($platform.process_fork) === "function" && $platform.process_fork !== undefined`
            raise NotImplementedError, 'workers: need a platform with process_fork (node cluster)'
          end
          @cluster_members = []
          if `$platform.process_is_primary()`
            cluster_controller
          else
            @worker = true
            cluster_worker_setup
            listen(&on_listening)
          end
        else
          listen(&on_listening)
        end
        self
      end

      def stop
        return self unless self.class.stoppable?
        if @cluster_members && !@worker
          @cluster_members.each { |member| `$platform.ipc_worker_kill(#{member})` }
          @cluster_members = []
        elsif @server_handle
          @backend.close(@server_handle)
          @server_handle = nil
        end
        @listening = false
        self.class.running_instance = nil if self.class.running_instance == self
        self
      end

      def listening?
        @listening
      end

      # The port actually listening - the given one, or the ephemeral one
      # the platform picked when the server was built with port: 0.
      def listening_port
        return @port unless @listening && @server_handle
        port = @backend.listening_port(@server_handle)
        port.nil? ? @port : port
      end

      # Publish a message to all WebSocket clients subscribed to the
      # channel. Non-string messages are converted with #to_json. In
      # cluster mode the message is forwarded to all worker processes.
      def publish(channel, message)
        channel = channel.to_s unless channel.is_a?(String)
        message = message.to_json unless message.is_a?(String)
        if @worker
          @backend.publish_local(channel, message)
          `$platform.ipc_send(#{channel}, #{message})`
        elsif @cluster_members && !@worker
          @cluster_members.each { |member| `$platform.ipc_worker_send(#{member}, #{channel}, #{message})` }
        else
          @backend.publish_local(channel, message)
        end
        true
      end

      # Backend event flow: the backend calls these for every event.
      # They are part of the backend contract, not meant for direct use.

      # Called by the backend for a plain HTTP request, with the
      # Request and Response objects already built.
      def call_request(req, res)
        begin
          outcome =
            if @on_request
              @on_request.call(req, res)
            else
              res.status = 501
              res.write 'Not Implemented'
              nil
            end
        rescue StandardError => e
          handler_error(e, res)
          return
        end
        # The handler may have awaited and answer a Promise; sync handlers
        # answer a value, and Promise.resolve hands that through at once -
        # sync handlers keep the exact same flow as before async.
        `Promise.resolve(#{outcome})`.then { res.finish unless res.finished? }
          .fail {|error| handler_error(error, res) }
      end

      # Called by the backend for an upgrade request. +handles+ is a
      # backend specific object carrying what #accept_upgrade needs.
      def call_upgrade(req, res, handles)
        begin
          outcome =
            if @on_ws
              @on_ws.call(req, res)
            else
              res.status = 426
              res.write 'Upgrade Required'
              nil
            end
        rescue StandardError => e
          upgrade_error(e, res)
          return
        end
        `Promise.resolve(#{outcome})`.then { complete_upgrade(req, res, handles) }
          .fail {|error| upgrade_error(error, res) }
      end

      # Called by the backend after a WebSocket upgrade completed. ws_js
      # must carry a reference to its Ruby Net::HTTP::Server::WebSocket in
      # the property rb_ws (see the backend). +options+ is the options
      # hash and +block+ the block given to Response#upgrade; both
      # register handlers, the block first, and the :open event fires
      # after them.
      def handle_ws_open(ws_js, options, block = nil)
        ws = WebSocket.new(@backend, ws_js)
        %x{
          ws_js.rb_ws = #{ws};
          ws_js.subscribe = (channel) => { #{ws}.$subscribe(channel); };
          ws_js.unsubscribe = (channel) => { #{ws}.$unsubscribe(channel); };
        }
        ws.setup_handlers(options.is_a?(Hash) ? options : {})
        block&.call(ws)
        ws_event(ws, :open)
        ws
      end

      # Called by the backend for a WebSocket message (data is a String).
      def handle_ws_message(rb_ws, data)
        ws_event(rb_ws, :message, data)
      end

      # Called by the backend when a WebSocket closes.
      def handle_ws_close(rb_ws, code)
        @backend.forget(rb_ws)
        ws_event(rb_ws, :close, code)
      end

      # Called by the backend when the WebSocket write buffer drained.
      def handle_ws_drain(rb_ws)
        ws_event(rb_ws, :drain)
      end

      def backend
        @backend
      end

      private

      # The response when a handler failed: log, and answer a 500 while
      # the response has not gone out yet.
      def handler_error(error, res)
        @logger.error { "request handler raised #{error_text(error)}" }
        return if res.finished?
        res.status = 500
        res.write 'Internal Server Error'
        begin
          res.finish
        rescue StandardError
          # the socket is broken already; drop it
          %x{
            let raw = #{res.raw};
            if (typeof raw.destroy === "function") { raw.destroy(); }
          }
        end
      end

      # a rejection can carry a Ruby exception or a plain JavaScript
      # error, and only the first knows #full_message (Object carries a
      # $full_message stub that raises, so test the class marker)
      def error_text(error)
        `error.$$is_exception ? error.$full_message() : String(error)`
      end

      def upgrade_error(error, res)
        @logger.error { "upgrade handler raised #{error_text(error)}" }
        return if res.finished? || res.websocket?
        begin
          res.finish
        rescue StandardError
          nil
        end
      end

      def complete_upgrade(req, res, handles)
        if res.websocket?
          @backend.accept_upgrade(req, res, handles)
        elsif !res.finished?
          res.finish
        end
      end

      # WebSocket event handlers may be async too; a failure is logged,
      # never thrown back into the event loop.
      def ws_event(ws, event, data = nil)
        outcome = ws.dispatch(event, data)
        return outcome unless `outcome && typeof outcome.then === "function"`
        `Promise.resolve(#{outcome})`
          .fail {|error| @logger.error { "websocket on_#{event} handler raised #{error_text(error)}" } }
      end

      def listen(&on_listening)
        callback = proc do
          @listening = true
          @logger.info { "Server is running on #{@scheme}://#{@host}:#{listening_port}" }
          on_listening.call if on_listening
        end
        @server_handle = @backend.listen(@host, @port, @scheme, @tls, callback)
      end

      def cluster_controller
        @logger.info { "Cluster Controller PID: #{`process.pid`}" }
        relay = proc do |worker, channel, message|
          @cluster_members.each do |member|
            next if member == worker
            `$platform.ipc_worker_send(#{member}, #{channel}, #{message})`
          end
        end
        `$platform.ipc_on_cluster_message(#{relay})`
        @workers.times { @cluster_members << `$platform.process_fork()` }
        nil
      end

      def cluster_worker_setup
        publish_local = proc do |channel, message|
          @backend.publish_local(channel, message)
        end
        `$platform.ipc_on_worker_message(#{publish_local})`
      end
    end
  end

  HTTPServer = HTTP::Server
end
