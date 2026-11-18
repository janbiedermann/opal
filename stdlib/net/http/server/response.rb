module Net
  module HTTP
    class Server
      # The response for a request. Data passed to #write is buffered
      # until #finish sends status, headers and body.
      class Response
        # internal use: created by the backends
        def initialize(backend, request, raw, upgrade: false)
          @backend = backend
          @request = request
          @raw = raw
          @upgrade_request = upgrade
          @status = 200
          @headers = {}
          @chunks = []
          @finished = false
          @outcome = nil
          @ws_options = nil
          @ws_block = nil
          @hijacked = false
        end

        attr_reader :request, :status

        def status=(code)
          @status = code.to_i
        end

        def headers
          @headers
        end

        def [](name)
          @headers[name.downcase]
        end

        def []=(name, value)
          @headers[name.downcase] = value
        end

        # Write a chunk of the response body.
        def write(data)
          raise 'response already finished' if @finished
          @chunks << data
          self
        end

        # Accept the upgrade request (only meaningful inside the on_ws
        # handler). Options: on_open, on_message, on_close and on_drain
        # callables, called with (ws, ...). With a block instead (or as
        # well), the block runs with the new connection before the :open
        # event, so handlers go through WebSocket#on:
        #
        #   res.upgrade {|ws| ws.on(:message) {|ws, m| ws.write(m) } }
        def upgrade(options = {}, &block)
          raise 'upgrade can only be called in the on_ws handler' unless @upgrade_request
          @outcome = :websocket
          @ws_options = options
          @ws_block = block
          self
        end

        def websocket?
          @outcome == :websocket
        end

        # internal use
        def websocket_options
          @ws_options
        end

        # internal use: the block given to #upgrade
        def websocket_block
          @ws_block
        end

        # -- hijack ----------------------------------------------------------

        # Whether the connection can be handed to the application: an
        # HTTP/1 connection (an HTTP/2 stream shares one) whose response
        # has not gone out yet, and not a WebSocket handshake - those go
        # through #upgrade.
        def hijackable?
          !@finished && !websocket? && !@upgrade_request && @backend.hijackable?
        end

        # Take the connection over (Rack's full hijack): the server writes
        # no HTTP response for this request at all, and the connection -
        # a Net::HTTP::Server::Hijack IO over the socket - is the caller's
        # from here on. Answers nil when the connection cannot be
        # hijacked; then the response still has to be finished normally.
        def hijack
          return nil unless hijackable?
          io = @backend.hijack(@raw)
          return nil if io.nil?
          take_over
          io
        end

        # The response-header form of hijacking (Rack's partial hijack):
        # status and headers go out, the buffered body is dropped, and the
        # block is called with the connection IO. Answers false when the
        # connection cannot be hijacked.
        def partial_hijack
          return false unless hijackable?
          @backend.write_status(@status, @headers, @raw)
          io = @backend.hijack(@raw, send_headers: true)
          return false if io.nil?
          take_over
          yield io
          true
        end

        def hijacked?
          @hijacked
        end

        # internal use: the raw backend handle (node ServerRequest/
        # ServerResponse, or a socket for rejected upgrades)
        def raw
          @raw
        end

        def finished?
          @finished
        end

        # Send status line, headers and the buffered body, then end the
        # response.
        def finish
          return self if @finished
          @finished = true
          return self if websocket?
          @backend.write_status(@status, @headers, @raw)
          @chunks.each { |chunk| @backend.write_chunk(chunk, @raw) }
          @backend.end_response(@raw)
          self
        end

        private

        # The application owns the connection now: no HTTP response goes
        # out (finish is already satisfied) and the buffered body drops.
        def take_over
          @hijacked = true
          @finished = true
          @chunks = []
        end
      end
    end
  end
end
