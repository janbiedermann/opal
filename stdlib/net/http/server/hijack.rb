# backtick_javascript: true

module Net
  module HTTP
    class Server
      # The raw connection a hijacked request hands to the application
      # (Response#hijack, and the Rack handler's env['rack.hijack']): an
      # IO over the HTTP/1 socket. The server stops speaking HTTP on that
      # connection - the application's first byte is the wire's next byte.
      #
      # The write side is immediate: #write hands the bytes to the socket,
      # which queues them, so a write neither blocks nor loses data
      # (#pending reports what is still queued). The read side belongs to
      # the event loop: bytes are buffered as the socket delivers them,
      # and a read answers what has already come in or raises
      # IO::EAGAINWaitReadable (an Errno::EAGAIN carrying IO::WaitReadable)
      # when nothing has yet. A hijacked connection therefore never blocks the server;
      # #on_data says when there is more to read.
      #
      # Reads and writes carry text: a read decodes the bytes as UTF-8, a
      # write encodes them the same way (Opal strings hold characters, not
      # bytes, as everywhere in this library).
      class Hijack < ::IO
        # internal use: created by the backend from the seam's handle
        # pair {socket:, fd:}
        def initialize(backend, pair)
          @backend = backend
          @raw = pair
          @closed = false
          @ended = false
          @handlers = []
          %x{
            self.hijack_queue = [];
            var io = self;
            var socket = #@raw.socket;
            socket.on('data', (chunk) => {
              self.hijack_queue.push(chunk);
              io.$hijack_arrive();
            });
            socket.on('end', () => { io.$hijack_eof(); });
            socket.on('close', () => { io.$hijack_eof(); });
            if (socket.readableEnded) io.$hijack_eof();
          }
        end

        # -- reading --------------------------------------------------------

        # Register a handler called whenever data arrives on the
        # connection (and once when the peer closes it); it is called with
        # this IO and reads the bytes itself. Data that arrived before the
        # handler was registered is delivered straight away, so a handler
        # never misses a byte.
        def on_data(&handler)
          @handlers << handler
          handler.call(self) if `#@ended || self.hijack_queue.length > 0`
          self
        end

        # Reads like IO#sysread: up to length bytes, at least one. It
        # raises IO::EAGAINWaitReadable when nothing has arrived, and EOFError
        # once the connection closed and the buffer drained.
        def sysread(length, out_string = nil)
          raise NotImplementedError, 'out_string buffer is currently not supported' unless out_string.nil?
          raise IOError, 'closed stream' if closed_for_reading?
          data = hijack_take(length)
          return data unless data.nil?
          raise EOFError, 'end of file reached' if @ended
          raise IO::EAGAINWaitReadable, 'Read failed: temporary would block'
        end

        def readpartial(maxlen, out_string = nil)
          sysread(maxlen, out_string)
        end

        # What has arrived, nil once the connection closed and the buffer
        # drained. With no length given it never waits for the connection
        # to close: it answers everything buffered so far.
        def read(maxlen = nil)
          raise IOError, 'closed stream' if closed_for_reading?
          data = hijack_take(maxlen)
          return data unless data.nil?
          return nil if @ended
          raise IO::EAGAINWaitReadable, 'Read failed: temporary would block'
        end

        # The next line up to and including the separator, out of what has
        # arrived. With no complete line buffered it raises the EAGAIN uclass,
        # unless the connection closed - then the partial line ends the
        # read, as IO#gets does.
        def gets(sep = "\n")
          raise IOError, 'closed stream' if closed_for_reading?
          line = hijack_line(sep)
          return line if line != false
          return nil if @ended
          raise IO::EAGAINWaitReadable, 'Read failed: temporary would block'
        end

        # Every line the connection has sent, yielded as they are
        # available. It stops at the end of the connection and raises
        # IO::EAGAINWaitReadable when the next line has not arrived yet.
        def each_line(sep = "\n")
          return to_enum(:each_line, sep) unless block_given?
          while (line = gets(sep))
            yield line
          end
          self
        end

        alias each each_line

        def eof?
          @ended && `self.hijack_queue.length === 0`
        end

        # -- writing --------------------------------------------------------

        def write(*objects)
          raise IOError, 'closed stream' if @closed || `#@raw.socket.destroyed`
          written = 0
          objects.each do |object|
            text = object.to_s
            written += `(() => { var n = Buffer.byteLength(String(#{text}), 'utf8'); #@raw.socket.write(String(#{text})); return n; })()`
          end
          written
        end

        def <<(object)
          write(object)
          self
        end

        # Writes go straight to the socket, so there is nothing to flush;
        # #pending answers what the socket has not sent yet.
        def flush
          raise IOError, 'closed stream' if @closed
          self
        end

        # Bytes the socket has not written yet.
        def pending
          return 0 if @closed
          queued = `#@raw.socket.writableLength`
          queued.nil? ? 0 : queued
        end

        # -- the connection --------------------------------------------------

        # Ends the connection: a graceful close, the other side keeps
        # writing until it notices.
        def close
          return nil if @closed
          @closed = true
          @ended = true
          %x{
            var socket = #@raw.socket;
            socket.removeAllListeners('data');
            if (!socket.destroyed) socket.end();
          }
          nil
        end

        def closed?
          @closed
        end

        def open?
          !@closed && `!#@raw.socket.destroyed`
        end

        def fileno
          fd = `#@raw.fd`
          fd.nil? ? nil : fd
        end

        def to_io
          self
        end

        # internal use: run the on_data handlers, guarded so an
        # application error cannot take the event loop down
        def hijack_arrive
          @handlers.each do |handler|
            begin
              handler.call(self)
            rescue StandardError => e
              @backend.hijack_error(e)
            end
          end
          nil
        end

        # internal use: the peer ended the connection
        def hijack_eof
          return nil if @ended
          @ended = true
          hijack_arrive
        end

        private

        def closed_for_reading?
          @closed || `self.hijack_queue === undefined`
        end

        # internal use: pull at most length bytes (all of them when nil)
        # out of the arrival queue; nil when the queue is empty
        def hijack_take(length)
          %x{
            var q = self.hijack_queue;
            if (q.length === 0) return nil;
            var data = Buffer.concat(q);
            var cut = (length === nil || length === undefined) ? data.length : Math.min(data.length, length);
            self.hijack_queue = cut >= data.length ? [] : [data.subarray(cut)];
            return data.subarray(0, cut).toString('utf8');
          }
        end

        # internal use: the next line out of the queue, or false when its
        # separator has not arrived yet; at the end of the connection it
        # answers the whole buffer, the last line without a separator
        def hijack_line(sep)
          %x{
            var q = self.hijack_queue;
            if (q.length === 0) return false;
            var data = Buffer.concat(q);
            var separator = (sep === nil || sep === undefined) ? null : String(sep);
            var cut = -1;
            if (separator === null) {
              if (#@ended) cut = data.length;
            } else if (separator.length === 1) {
              // a one character separator is searched in bytes: it is
              // ASCII, so the character and the byte agree
              var at = data.indexOf(separator.charCodeAt(0));
              if (at >= 0) cut = at + 1;
              else if (#@ended) cut = data.length;
            } else {
              var text = data.toString('utf8');
              var where = text.indexOf(separator);
              if (where >= 0) cut = Buffer.byteLength(text.slice(0, where + separator.length), 'utf8');
              else if (#@ended) cut = data.length;
            }
            if (cut < 0) return false;
            self.hijack_queue = cut >= data.length ? [] : [data.subarray(cut)];
            return data.subarray(0, cut).toString('utf8');
          }
        end
      end
    end
  end
end
