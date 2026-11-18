module Net
  module HTTP
    class Server
      # A WebSocket connection, handed to the on_open handler and passed
      # to every event handler.
      class WebSocket
        # internal use: created by the server backends
        def initialize(backend, raw)
          @backend = backend
          @raw = raw
          @handlers = {}
          @open = false
        end

        # The events #on accepts (the matching option of Response#upgrade
        # is named on_<event>).
        EVENTS = %w[open message close drain].freeze

        # Register a handler for one event: :open, :message, :close or
        # :drain, taking the same arguments as the matching option of
        # Response#upgrade. Handlers run in registration order, after the
        # options given to #upgrade, and #on is the sugar form:
        #
        #   res.upgrade do |ws|
        #     ws.on(:message) {|ws, message| ws.write(message) }
        #   end
        def on(event, &handler)
          event = event.to_s.delete_prefix('on_')
          unless EVENTS.include?(event)
            raise ArgumentError, "unknown WebSocket event #{event.inspect}, expected one of #{EVENTS.join(', ')}"
          end
          ((@handlers[event] ||= []) << handler)
          self
        end

        # internal use: called by the server with the options given to
        # Response#upgrade (on_open, on_message, on_close, on_drain)
        def setup_handlers(handlers)
          handlers.each do |name, handler|
            next if handler.nil?
            event = name.to_s.delete_prefix('on_')
            if EVENTS.include?(event)
              (@handlers[event] ||= []) << handler
            end
          end
          nil
        end

        # internal use: called by the backend/server to dispatch
        # :open, :message, :close and :drain events to the handlers
        # registered by #on and by Response#upgrade's options
        def dispatch(event, data = nil)
          handlers = @handlers[event.to_s]
          case event
          when :open
            @open = true
            handlers&.each { |handler| handler&.(self) }
          when :message
            handlers&.each { |handler| handler&.(self, data) }
          when :close
            @open = false
            handlers&.each { |handler| handler&.(self, data) }
          when :drain
            handlers&.each { |handler| handler&.(self) }
          end
        end

        def open?
          @open
        end

        # Send data (a String) to the client.
        def write(data)
          @backend.ws_send(@raw, data)
          self
        end

        def close(code = nil)
          @open = false
          @backend.ws_close(@raw, code)
          self
        end

        # Subscribe this connection to a pubsub channel of the server;
        # Net::HTTPServer#publish delivers a message to all connections
        # subscribed to a channel.
        def subscribe(channel)
          @backend.subscribe(self, channel)
          self
        end

        def unsubscribe(channel)
          @backend.unsubscribe(self, channel)
          self
        end

        # Bytes waiting in the write buffer, -1 when closed.
        def pending
          @backend.ws_pending(@raw)
        end

        # internal use
        def raw
          @raw
        end
      end
    end
  end
end
