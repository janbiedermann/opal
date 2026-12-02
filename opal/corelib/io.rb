# helpers: platform, coerce_to, coerce_to_or_nil, coerce_to_or_raise, str, mode_to_flags, raise, send, yield1, hash_new, hash_get, to_ary, pop_exception, deny_frozen_access
# backtick_javascript: true

require 'io/buffer'

class ::IO
  include ::Enumerable

  SEEK_SET = 0
  SEEK_CUR = 1
  SEEK_END = 2

  READABLE = 1
  PRIORITY = 2
  WRITABLE = 4

  # applications rescue IO::WaitReadable rather than the errno.
  module WaitReadable
  end

  module WaitWritable
  end

  # Ruby's non-blocking IO contract: a read or write that would block
  # answers IO::EAGAINWaitReadable / IO::EAGAINWaitWritable - a subclass of
  # the Errno class that also carries these marker modules (Errno::EAGAIN
  # itself does NOT carry them; the uclass per errno number is where they
  # live). CRuby names the EWOULDBLOCK spellings the very same classes.
  class EAGAINWaitReadable < ::Errno::EAGAIN
    include ::IO::WaitReadable
  end

  class EAGAINWaitWritable < ::Errno::EAGAIN
    include ::IO::WaitWritable
  end

  if ::Errno::EWOULDBLOCK == ::Errno::EAGAIN
    # (one class per errno number, so EWOULDBLOCKWait* are the same
    # constants - CRuby shares its uclasses the same way)
    EWOULDBLOCKWaitReadable = EAGAINWaitReadable
    EWOULDBLOCKWaitWritable = EAGAINWaitWritable
  else
    class EWOULDBLOCKWaitReadable < ::Errno::EWOULDBLOCK
      include ::IO::WaitReadable
    end

    class EWOULDBLOCKWaitWritable < ::Errno::EWOULDBLOCK
      include ::IO::WaitWritable
    end
  end

  %x{
    const DEFAULT_BUFFER_SIZE = #{::IO::Buffer::DEFAULT_SIZE};

    function check_readable(io) {
      if (io.closed === "both") #{raise IOError, 'closed stream'};
      if (io.closed === "read") #{raise IOError, 'not opened for reading'};
    }

    function check_writable(io) {
      if (io.closed === "both") #{raise IOError, 'closed stream'};
      if (io.closed === "write") #{raise IOError, 'not opened for writing'};
    }

    function is_nil(v) {
      return v === nil || v === undefined || v === null;
    }

    function truthy(v) {
      return !(v === nil || v === false || v === undefined || v === null);
    }

    function check_open(io) {
      if (io.closed === "both") #{raise IOError, 'closed stream'};
    }

    // CRuby's ungetc/ungetbyte: pushed-back bytes sit on top of the stream
    // and the next reads consume them before the file data. The stack is a
    // plain byte array whose index 0 is the next byte to read; each call
    // prepends its block, so separate calls stack LIFO while the bytes of
    // one String come out in order. The position keeps CRuby's bookkeeping:
    // pushing decrements it, consuming increments it, so it can sit below
    // the physical read offset (which is the position plus the pending count).
    function unget_push(io, bytes) {
      if (bytes.length === 0) return;
      let u = io.unget;
      if (u === undefined || u === nil) u = io.unget = [];
      for (let i = bytes.length - 1; i >= 0; i--) u.unshift(bytes[i]);
      io.pos -= bytes.length;
    }

    // Move up to max of the pending bytes into the head of io.buffer and
    // return how many were moved (0 when nothing is pending); the position
    // moves with them, so the read loops stay one consistent frame: the
    // buffer head and io.pos both point at the start of the file region.
    function unget_drain(io, max) {
      let u = io.unget;
      if (u === undefined || u === nil || u.length === 0) return 0;
      let n = Math.min(u.length, max);
      if (io.buffer.$size() < n) io.buffer.$resize(n);
      let dv = io.buffer.data_view;
      for (let i = 0; i < n; i++) dv.setUint8(i, u[i]);
      io.unget = n === u.length ? nil : u.slice(n);
      io.pos += n;
      return n;
    }

    function unget_has(io) {
      let u = io.unget;
      return u !== undefined && u !== nil && u.length > 0;
    }

    // CRuby's sysread/sysseek refuse to run while the getc/unget buffer
    // holds bytes a raw read would skip; gets/readline leave such a buffer
    // behind (IO#read itself does not, and seek/pos= clear both).
    function check_buffered(io, op) {
      if (unget_has(io) || io.buffered === true)
        $raise(Opal.IOError, op + ' for buffered IO');
    }

    // CRuby keeps IO#write bytes in a userspace buffer until sync/flush/
    // close pushes them through the encoder to the fd. The emulated stream
    // writes straight through, but the buffer's *error surface* is modeled:
    // write collects the pending bytes here and flush/close runs them, so
    // a closed pipe answers EPIPE at flush/close - CRuby's write(2) does -
    // and not before. A failed direct write (syswrite, and the sync and
    // nonblocking flushes that follow an IO#write) discards the buffer the
    // way CRuby's io_buffer_clear does; a failed plain flush keeps it, as
    // C's fflush does, so the next flush/close retries and raises again.
    function flush_pending(io, keep_on_error) {
      // (the syswrite tail's fsync re-enters flush: the outer dive is
      // delivering right now and must not see the queue again; the guard
      // tests === true because the cleared marker is Opal nil, truthy in JS)
      if (io.flushing === true) return;
      let p = io.write_pending;   // the outer dive is delivering right now,
      if (p === undefined || p === nil || p === null) return; // and must not see the queue again)
      let healthy = io.pending_queued_healthy;
      io.buffered_w = nil; // (the dive's own syswrite calls must not trip
      io.flushing = true;  // the syswrite-after-buffered-write warning)
      try {
        while (p.length) {
          io.$syswrite(p[0]);
          p.shift();
        }
        io.write_pending = nil;
        io.pending_queued_healthy = nil;
        io.pending_bytes = 0;
      } catch (e) {
        // (a failed syswrite dive clears the queue as its own buffer, for
        // the caller is precisely that queued content: a plain flush keeps
        // it, C's fflush semantics)
        if (keep_on_error) {
          io.write_pending = p;
          io.pending_queued_healthy = healthy;
        } else {
          io.write_pending = nil;
          io.pending_queued_healthy = nil;
          io.pending_bytes = 0;
        }
        throw e;
      }
      finally { io.flushing = nil; }
    }

    // io_purge_failed: a failed direct write (syswrite, write_nonblock, and
    // the sync writes' flushes) drops the pending IO#write bytes along
    // with the buffer's live-state markings.
    function purge_failed(io) {
      io.write_pending = nil;
      io.pending_queued_healthy = nil;
      io.pending_bytes = 0;
      let pp = $platform.pipes && $platform.pipes[io.fd];
      if (pp) pp.had_data = false;
    }

    // CRuby's rb_io_close runs the buffered IO#write content through the
    // encoder: pending bytes of a pipe whose other end has gone raise
    // EPIPE - their content is live buffered state once the pipe had
    // delivered, or was queued while the pipe was open - while a buffer
    // discarded by the failed direct writes (io_buffer_clear) leaves close
    // silent. Plain files always flush: their data must reach the disk.
    function close_finalize(io) {
      let p = io.write_pending;
      let pending = p !== undefined && p !== nil && p !== null && p.length > 0;
      let pp = $platform.pipes && $platform.pipes[io.fd];
      if (pending && truthy(io.pipe) && $platform.pipe_end_closed(io.fd) &&
          (io.pending_queued_healthy === true || (pp && pp.had_data === true)))
        $raise(#{::Errno::EPIPE});
      try {
        flush_pending(io);
      } catch { /* the fd goes regardless, and quietly */ }
    }

    // The seek/sysseek shared body. CRuby runs the offset through rb_big2long
    // (RangeError ahead of any EINVAL) and both clear the getc buffer; only
    // sysseek takes the buffered-stream check, seek must run after ungetc.
    function do_sysseek(io, offset, whence) {
      // (seek/sysseek push the buffered IO#write bytes through before the
      // move, and SEEK_END then measures the file with them inside)
      flush_pending(io);
      let sz = io.$stat().$size();
      offset = $coerce_to_or_raise(offset, Opal.Integer, "to_int");
      if (offset >= Math.pow(2, 63) || offset < -Math.pow(2, 63))
        $raise(Opal.RangeError, "bignum too big to convert into 'long'");
      let new_pos = nil;
      if (whence === 0 || whence === 'SET') {
        if (offset < 0) $raise(#{::Errno::EINVAL}, 'wrong value for offset');
        new_pos = offset;
      } else if (whence === 1 || whence === 'CUR') {
        new_pos = io.pos + offset;
      } else if (whence === 2 || whence === 'END') {
        new_pos = sz + offset;
      } else if (truthy(whence)) {
        $raise(#{::Errno::EINVAL}, 'wrong value for whence');
      }
      io.pos = new_pos;
      io.unget = nil;
      io.buffered = nil;
      return new_pos;
    }

    // The sysread/readpartial shared body. io_partial tells the two apart
    // where CRuby's rb_io_readpartial and rb_io_sysread differ: the length-0
    // out_string answer (readpartial clears the buffer, sysread leaves it),
    // and the buffered-stream guard carries the caller's own name.
    function do_sysread(io, length, out_string, io_partial, nb, exc) {
      let buf = nil;
      if (out_string !== nil) {
        buf = $coerce_to_or_raise(out_string, Opal.String, 'to_str');
        // (a primitive String is Opal's frozen literal; CRuby refuses a
        // frozen buffer before the closed-stream and length checks run)
        if (typeof buf === 'string')
          $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + buf + '"');
        $deny_frozen_access(buf);
      }

      try {
        // (CRuby reports the closed stream before anything the length
        // argument could answer, and its EOFError carries this message)
        check_open(io);
        // (CRuby's stdio runs the buffered IO#write content through before
        // any read of the same stream, so a buffered write is visible to
        // the next read; pipes get the same delivery order)
        flush_pending(io);
        if (io.opened === 'write') #{raise IOError, 'not opened for reading'};
        check_readable(io);
        // (only the raw sysread refuses a stream whose buffer holds unread
        // bytes; readpartial is the buffered reader and merges them instead)
        if (!io_partial) check_buffered(io, 'sysread');
        if (length !== nil && length < 0)
          $raise(Opal.ArgumentError, 'negative string size (or size too big)');
        // (the length runs through rb_long2int: out of the signed long range
        // it raises; the Infinity sentinel, nil and Infinity stay exempt)
        if (Number.isFinite(length) && (length >= Math.pow(2, 63) || length < -Math.pow(2, 63)))
          $raise(Opal.RangeError, "bignum too big to convert into 'long'");

        let enc = #{::Encoding::BINARY};
        if (length === 0) {
          if (buf !== nil && io_partial) Opal.set_string_data(buf, '');
          return buf !== nil ? buf : $str('', enc);
        }

        // (the emulated IO.pipe ends hold their data in the platform's pipe
        // table; an empty pipe whose writer is still open is NOT at EOF for
        // the nonblocking read - CRuby's read(2) answers EAGAIN there)
        let pipe_emu = $platform.pipes !== undefined && $platform.pipes[io.fd];
        let pipe_open_writer = pipe_emu !== undefined && pipe_emu !== false && !pipe_emu.wclosed;

        if (io.$eof() && !(nb && pipe_open_writer)) {
          if (buf !== nil) Opal.set_string_data(buf, '');
          if (nb && !exc) return nil;
          $raise(Opal.EOFError, 'end of file reached');
        }

        // the true limit will be the smaller of:
        // - max JS String size, which is Number.MAX_SAFE_INTEGER
        // - max ArrayBuffer size, which is implementation dependend
        // pending ungets answer first (readpartial/read_nonblock merge them
        // with the file region, up to the length bound; sysread refused any
        // pending bytes with the buffered check above)
        let un = unget_drain(io, length === nil ? Infinity : length),
          read_end = length === nil ? Infinity : io.pos + (length - un),
          read_len = io.buffer.$size(),
          bytes_read = 0,
          total_bytes_read = un;
        while (io.pos < read_end) {
          if ((io.pos + read_len) > read_end) read_len = read_end - io.pos;
          let s = io.buffer.$size();
          if (s < (total_bytes_read + read_len)) io.buffer.$resize(s + read_len);
          bytes_read = $platform.io_read(io.fd, io.buffer, total_bytes_read, io.pos, read_len, io.file);
          total_bytes_read += bytes_read;
          io.pos += bytes_read;
          if (bytes_read < read_len) break;
        }
        if (total_bytes_read === 0) {
          if (buf !== nil) Opal.set_string_data(buf, '');
          if (nb && (pipe_open_writer || !io.$eof())) {
            // (a pipe with the writer alive but no data written: CRuby's
            // nonblocking read(2) answers EAGAIN through its WaitReadable
            // uclass, IO::EAGAINWaitReadable)
            if (!exc) return #{:wait_readable};
            $raise(#{::IO::EAGAINWaitReadable});
          }
          if (nb && !exc) return nil;
          $raise(Opal.EOFError, 'end of file reached');
        }
        let result = io.buffer.$get_raw_string(0, total_bytes_read, enc, false);
        if (buf !== nil) {
          // CRuby fills the given buffer and answers it, keeping the
          // buffer's own encoding tag
          Opal.set_string_data(buf, result.valueOf());
          return buf;
        }
        return result;
      } finally {
        // shrink buffer to original size, freeing memory
        if (io.buffer.$size() !== DEFAULT_BUFFER_SIZE) io.buffer.$resize(DEFAULT_BUFFER_SIZE);
      }
    }

    // Emulated dup(2): reopen a descriptor as a fresh one. Real paths go
    // through io_open_path (minus O_TRUNC/O_CREAT: a dup never truncates);
    // non-path streams (the STD streams' '<STDOUT>', ttys) go through
    // /proc/self/fd/N; emulated pipes and any failure fall back to sharing
    // the descriptor number, which is what the pre-dup model always did.
    function dup_fd_of(other) {
      const o = Opal.File.Constants;
      const flags = (other.flags | 0) & ~(o.TRUNC | o.CREAT);
      const p = (other.path !== nil && other.path !== undefined) ? String(other.path) : null;
      if (p && !p.startsWith('<')) {
        try { return $platform.io_open_path(p, flags); }
        catch (e) { if (e && e.$$class) $pop_exception(e); }
      }
      if (!truthy(other.pipe)) {
        try { return $platform.io_open_path('/proc/self/fd/' + other.fd, flags); }
        catch (e) { if (e && e.$$class) $pop_exception(e); }
      }
      return other.fd;
    }

    function flags_readonly(flags) {
      const o = Opal.File.Constants;
      return ((flags & o.RDWR == o.RDWR) || (flags & o.WRONLY == o.WRONLY) || (flags & o.APPEND == o.APPEND)) ?
        false : true;
    }

    // code for '\r' is 13, code for '\n' is 10
    function is_sep(sep_bytes, sep_len, data_view, pos, check_rn) {
      let byte = data_view.getUint8(pos);
      if (check_rn && 13 === byte && 10 === data_view.getUint8(pos + 1)) {
        return true;
      }
      if (sep_bytes[0] === byte) {
        for (let i = 1; i < sep_len; i++) {
          if (sep_bytes[i] !== data_view.getUint8(pos + i)) return false;
        }
        return true;
      }
      return false;
    }

    function open_args_to_opts(open_args) {
      let opts = $hash_new();
      for (const arg of open_args) {
        if (arg.$$is_string) {
          opts['$[]=']('mode', arg);
        } else if (arg.$$is_hash) {
          if (arg['$key?']('binmode')) opts['$[]=']('binmode', $hash_get(arg, 'binmode'));
          if (arg['$key?']('textmode')) opts['$[]=']('textmode', $hash_get(arg, 'textmode'));
          if (arg['$key?']('encoding')) opts['$[]=']('encoding', $hash_get(arg, 'encoding'));
          if (arg['$key?']('flags')) opts['$[]=']('flags', $hash_get(arg, 'flags'));
          if (arg['$key?']('mode')) opts['$[]=']('mode', $hash_get(arg, 'mode'));
          if (arg['$key?']('perm')) opts['$[]=']('perm', $hash_get(arg, 'perm'));
        }
      }
      return opts;
    }

    function common_read(p, l, f, o, binary) {
      let io;
      try {
        let path = $coerce_to_or_raise(p, Opal.String, "to_path");

        let opts = o;
        let open_args = $hash_get(opts, 'open_args');
        if (!is_nil(open_args)) opts = open_args_to_opts(open_args);

        opts['$[]=']('path', path);
        if (binary) opts['$[]=']('binmode', true);

        if (Opal.File['$directory?'](path)) $raise(#{::Errno::EISDIR});
        let fd = $platform.io_open_path(path.toString(), #{::File::Constants::RDONLY});
        io = Opal.IO.$new(fd, nil, opts);
        if (!is_nil(f)) {
          let off = $coerce_to_or_raise(f, Opal.Integer, "to_int");
          // (IO.read answers the ArgumentError from parse offset; binread
          // lets the negative reach lseek and reports the errno)
          if (off < 0 && !binary) $raise(Opal.ArgumentError, 'negative offset ' + off + ' given');
          if (off < 0) $raise(#{::Errno::EINVAL});
          io['$pos='](off);
        }
        return io.$read(l);
      } finally {
        if (io) io.$close();
      }
    }

    function common_write(p, d, f, o, binary) {
      let io;
      try {
        let path = $coerce_to_or_raise(p, Opal.String, "to_path");

        let opts = o, offset = f;
        if (offset.$$is_hash && Object.keys(opts.$$s || {}).length === 0) {
          offset = nil;
        } else if (offset.$$is_hash) {
          opts = offset;
          offset = nil;
        } else if (truthy(offset)) {
          offset = $coerce_to_or_raise(offset, Opal.Integer, "to_int");
        }
        let offset_given = truthy(offset) && offset >= 0;

        let flags = nil;

        let open_args = $hash_get(opts, 'open_args');
        if (!is_nil(open_args)) opts = open_args_to_opts(open_args);

        opts['$[]=']('path', path);
        let mode = $hash_get(opts, 'mode');

        if (truthy(mode)) {
          let mcoerced = $coerce_to_or_nil(mode, Opal.String, "to_str");
          mode = (mcoerced !== nil) ? mcoerced : mode;
          if (mode.$$is_string) {
            if (mode.includes(':')) mode = mode.split(':')[0];
            if (mode === '') $raise(Opal.ArgumentError, 'mode is a empty string');
            if (mode === 'r') $raise(Opal.IOError, 'not opened for writing');
            flags = Opal.mode_to_flags(mode);
          } else {
            flags = $coerce_to_or_raise(mode, Opal.Integer, "to_int");
          }
        }

        if (is_nil(open_args)) {
          let opt_flags = $hash_get(opts, 'flags');
          if (truthy(opt_flags)) flags = truthy(flags) ? (flags | opt_flags) : opt_flags;
          if (is_nil(flags)) flags = #{::File::Constants::WRONLY} | #{::File::Constants::CREAT};

          if (!offset_given && (flags & #{::File::Constants::APPEND}) !== #{::File::Constants::APPEND}) {
            flags |= #{::File::Constants::TRUNC};
          }
          if (flags_readonly(flags)) flags |= #{::File::Constants::WRONLY};
          opts['$[]=']('flags', flags);
        }

        let perm = $hash_get(opts, 'perm');
        perm = truthy(perm) ? $coerce_to_or_raise(perm, Opal.Integer, "to_int") : 0o666;

        let fd = $platform.io_open_path(path.toString(), flags, perm);
        io = Opal.IO.$new(fd, nil, opts);
        if (binary) io.$binmode();
        if (offset_given) io['$pos='](offset);
        return io.$write(d);
      } finally {
        if (io) io.$close();
      }
    }
  }

  class << self
    if `$platform.io_open_path`
      def binread(path, length = nil, offset = 0, **opts)
        # Behaves like IO.read, except that the stream is opened in binary mode with ASCII-8BIT encoding.
        `common_read(path, length, offset, opts, true)`
      end

      def binwrite(path, data, offset = nil, **opts)
        # Behaves like IO.write, except that the stream is opened in binary mode with ASCII-8BIT encoding.
        `common_write(path, data, offset, opts, true)`
      end
    else
      alias binread __not_implemented__
      alias binwrite __not_implemented__
    end

    if `$platform.io_open_path`
      def copy_stream(src, dst, src_length = nil, src_offset = nil)
        # Copies from the given src to the given dst, returning the number of bytes copied.
        %x{
          let src_opened = false, dest_opened = false, rpartial;
          // length and offset convert through to_int before anything
          // else: the mock specs count exactly one call whatever the
          // src/dst shape is. The coerce_to fast path answers whatever
          // to_int returned, so the Integer itself is checked here,
          // as CRuby's rb_check_type after RT2INT does.
          let class_name = function (v) {
            try { return v['$class']()['$name'](); } catch { return typeof v; }
          };
          if (src_length !== nil) {
            src_length = $coerce_to(src_length, Opal.Integer, 'to_int');
            if (!(src_length.$$is_number && Number.isInteger(src_length))) {
              $raise(Opal.TypeError, "can't convert " + class_name(src_length) + " to Integer");
            }
          }
          if (src_offset !== nil) {
            src_offset = $coerce_to(src_offset, Opal.Integer, 'to_int');
            if (!(src_offset.$$is_number && Number.isInteger(src_offset))) {
              $raise(Opal.TypeError, "can't convert " + class_name(src_offset) + " to Integer");
            }
          }
          // IO-like first, path conversion only for objects that do
          // not read or write: CRuby's io_copy_stream keeps an IO (a
          // Tempfile responds to to_path too) and converts the rest
          // through to_path
          if (!src['$respond_to?']('read') && !src['$respond_to?']('readpartial')) {
            if (src['$respond_to?']('to_path')) {
              // a to_path that answers a non-String is CRuby's TypeError
              src = $coerce_to(src.$to_path(), Opal.String, 'to_str');
            }
          }
          let src_io;
          if (src.$$is_string) {
            let fd = $platform.io_open_path(src.toString(), #{::File::Constants::RDONLY});
            src_opened = true;
            src_io = Opal.IO.$new(fd, 'r');
          } else {
            if (src['$respond_to?']('read')) {
              rpartial = false;
            } else if (src['$respond_to?']('readpartial')) {
              rpartial = true;
            } else if (src['$respond_to?']('gets')) {
              // (a real IO without :read still walks through readpartial,
              // CRuby's io_copy_stream dispatches on the IO class first)
              rpartial = true;
            } else {
              $raise(Opal.TypeError, 'src must respond to :read or :readpartial');
            }
            src_io = src;
          }
          if (!dst['$respond_to?']('write')) {
            if (dst['$respond_to?']('to_path')) {
              dst = $coerce_to(dst.$to_path(), Opal.String, 'to_str');
            }
          }
          let dst_io;
          if (dst.$$is_string) {
            // a named destination is opened like CRuby's "wb": created
            // and truncated, so a zero-length copy still leaves it empty
            let fd = $platform.io_open_path(dst.toString(), #{::File::Constants::CREAT} | #{::File::Constants::WRONLY} | #{::File::Constants::TRUNC});
            dest_opened = true;
            dst_io = Opal.IO.$new(fd, 'w');
          } else {
            if (!dst['$respond_to?']('write')) $raise(Opal.TypeError, 'dst must respond to :write');
            dst_io = dst;
          }

          let bsizes = [src_io, dst_io].map(function (io) {
            let size = io['$respond_to?']('stat') ? io.$stat().$blksize() : nil;
            return (size !== nil && size > 0) ? size : 1024;
          });

          let bsize = Math.min(bsizes[0], bsizes[1]);
          if (truthy(src_length)) bsize = Math.min(bsize, src_length);
          // (CRuby flushes the destination IO's own buffer before writing
          // through it, so an earlier buffered IO#write lands first and the
          // unbuffered copy chunks follow it; a mock destination has none)
          if (dst_io['$respond_to?']('flush')) dst_io.$flush();
          let total_bytes = 0, src_orig_pos = nil;
          if (truthy(src_offset)) {
            // an offset over a pipe is ESPIPE; the real stat check for
            // an OS pipe, and the platform's pipe table for the emulated
            // IO.pipe ends (whose fds are not OS pipes)
            let is_pipe =
              (src_io['$respond_to?']('stat') && src_io.$stat()['$pipe?']()) ||
              (Opal.platform.pipes != null && Opal.platform.pipes[src_io.fd] != null);
            if (is_pipe) $raise(#{::Errno::ESPIPE});
            if (!src_opened && src_io['$respond_to?']('pos')) src_orig_pos = src_io.pos;
            src_io['$pos='](src_offset);
          }

          let data;
          try {
            // a zero-length copy opens both sides (the named one is
            // created and truncated) but reads and writes nothing
            if (src_length !== 0) {
              do {
                if (truthy(src_length) && (total_bytes + bsize) > src_length) bsize = src_length - total_bytes;
                if (rpartial) {
                  try { data = src_io.$readpartial(bsize, nil); } catch (e) { $pop_exception(e); data = nil; }
                } else {
                  data = src_io.$read(bsize, nil);
                }
                if (truthy(data)) {
                  // (CRuby's io_copy_stream hands real IO destinations the
                  // unbuffered syswrite - that is what makes "does not use
                  // buffering when writing to STDOUT" observable)
                  total_bytes += dst_io['$respond_to?']('syswrite')
                    ? dst_io.$syswrite(data) : dst_io.$write(data);
                }
              } while (truthy(data) && (!truthy(src_length) || total_bytes < src_length));
            }
          } finally {
            if (truthy(src_offset) && !src_opened && src_io['$respond_to?']('pos=')) src_io['$pos='](src_orig_pos);
            if (src_opened) src_io.$close();
            if (dest_opened) dst_io.$close();
          }

          return total_bytes;
        }
      end
    else
      alias copy_stream __not_implemented__
    end

    alias for_fd new # Synonym for IO.new.

    if `$platform.io_open_path`
      def foreach(path, sep = $/, limit = nil, **opts, &block)
        # Calls the block with each successive line read from the stream.
        return enum_for(:foreach, path, sep, limit, **opts) unless block_given?
        %x{
          path = $coerce_to_or_raise(path, Opal.String, "to_path");

          if (sep['$is_a?'](Opal.Integer) && is_nil(limit)) {
            limit = sep;
            sep = $gvars['/'] ?? nil;
          }
          if (!is_nil(sep)) sep = $coerce_to_or_raise(sep, Opal.String, "to_str");

          if (truthy(limit)) {
            limit = $coerce_to_or_raise(limit, Opal.Integer, "to_int");
            if (limit < 0) {
              limit = nil;
            } else if (limit === 0) {
              $raise(Opal.ArgumentError, 'limit must be greater than 0');
            }
          }

          let io;
          try {
            let mode = opts['$delete']('mode');
            mode = truthy(mode) ? mode.split(':')[0] : 'r';
            let flags = Opal.mode_to_flags(mode);
            let fd = $platform.io_open_path(path.toString(), flags);
            let chomp = opts['$delete']('chomp');
            opts['$[]=']('path', path);
            io = Opal.IO.$new(fd, mode, opts);
            Opal.send(io, 'each', [sep, limit, $hash_new('chomp', chomp)], block);
            $gvars['_'] = nil;
          } finally {
            if (io) io.$close();
          }
          return nil;
        }
      end
    else
      alias foreach __not_implemented__
    end

    def open(fd, mode = nil, opts = :io_open_omitted_opts, &block)
      # Creates a new IO object, via IO.new with the given arguments.
      # With no block given, returns the IO object.
      # With a block given, calls the block with the IO object and returns the block’s value.
      # (CRuby's io_s_open is argc-aware like IO.new: the mode may stay unset,
      # IO.new then derives it from the descriptor, and any third *positional*
      # argument - nil or false included - is an arity error; Opal delivers
      # keyword arguments through that same slot, so only the non-Hash forms
      # can be refused here)
      %x{
        if (opts === 'io_open_omitted_opts') opts = nil;
        else if (!opts.$$is_hash)
          $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 1..2)');
        let io = Opal.IO.$new(fd, mode, opts === nil ? $hash_new() : opts);
        if (block === nil) return io;
        function close_ignoring_ioerror() {
          try {
            io.$close();
          } catch (e) {
            if (e.$$class !== Opal.IOError) throw e;
            $pop_exception(e);
          }
        }
        let result;
        try {
          result = block(io);
        } catch (e) {
          close_ignoring_ioerror();
          throw e;
        }
        close_ignoring_ioerror();
        return result;
      }
    end

    if `$platform.io_pipe`
      def pipe(ext_enc = nil, int_enc = nil, **opts, &block)
        # Creates a pair of pipe endpoints, read_io and write_io, connected to each other.
        %x{
          if (truthy(ext_enc) && !ext_enc['$is_a?'](Opal.Encoding)) {
            ext_enc = $coerce_to_or_raise(ext_enc, Opal.String, "to_str");
            if (is_nil(int_enc)) {
              let parts = ext_enc.split(':');
              ext_enc = parts[0];
              int_enc = parts[1] ?? nil;
            }
            if (ext_enc.includes('|')) ext_enc = ext_enc.split('|')[1];
            // A '-' names no encoding: skip it rather than fail to find it.
            if (String(ext_enc) === '-') ext_enc = nil;
            else ext_enc = Opal.Encoding.$find(ext_enc);
          }
          if (truthy(int_enc) && !int_enc['$is_a?'](Opal.Encoding)) {
            int_enc = $coerce_to_or_raise(int_enc, Opal.String, "to_str");
            if (String(int_enc) === '-') int_enc = nil;
            else int_enc = Opal.Encoding.$find(int_enc);
          }

          if (is_nil(ext_enc)) ext_enc = #{::Encoding.default_external};
          if (is_nil(int_enc)) int_enc = #{::Encoding.default_internal};
          if (ext_enc === int_enc) int_enc = nil;

          let fds = $platform.io_pipe();
          let read_fd = fds[0], write_fd = fds[1];

          let write_io = self.$allocate();
          write_io.$initialize(write_fd, 'w');
          write_io.$set_encoding(nil);
          write_io.pipe = true;

          let read_io = self.$allocate();
          read_io.$initialize(read_fd, 'r', $hash_new('external_encoding', ext_enc, 'internal_encoding', int_enc));
          read_io.pipe = true;

          if (block === nil) return [read_io, write_io];
          try {
            return block(read_io, write_io);
          } finally {
            read_io.$close();
            write_io.$close();
          }
        }
      end
    else
      alias pipe __not_implemented__
    end

    if `$platform.io_popen`
      def popen(env = {}, cmd = nil, mode = nil, **opts, &block)
        # Executes the given command cmd as a subprocess whose $stdin and $stdout are connected to a new stream io.
        %x{
          let js_opts = { stdio: 'pipe' };
          let args = null;
          if (env.$$is_hash) {
            js_opts.env = {};
            Opal.send(env, 'each', [], function (k, v) {
              js_opts.env[k.$to_s()] = v.$to_s();
            });
          } else {
            if (is_nil(mode) && truthy(cmd)) mode = cmd;
            cmd = env;
            env = nil;
          }
          if (cmd.$$is_array) {
            // the array form is [env_hash, command, arg1, ..., opts_hash];
            // the trailing options Hash must not become a shell argument
            // (CRuby's popen spawns it through the same parse as spawn)
            if (cmd.length > 1 && cmd[cmd.length - 1].$$is_hash) {
              Opal.send(cmd.pop(), 'each', [], function (k, v) { opts['$[]='](k, v); });
            }
            let command = cmd.shift();
            if (command.$$is_hash) {
              js_opts.env = js_opts.env || {};
              Opal.send(command, 'each', [], function (k, v) {
                js_opts.env[k.$to_s()] = v.$to_s();
              });
              command = cmd.shift();
            }
            // ([[cmd, argv0], args...]): CRuby execs cmd under the argv[0]
            // name argv0. The shell emulation reaches that through sh's
            // `exec -a`: the -c script names argv0, "$@" carries the args
            if (command.$$is_array && command.length === 2) {
              let sq = function (w) {
                return /^[A-Za-z0-9_@%+=:,./-]+$/.test(w)
                  ? w : "'" + String(w).replace(/'/g, "'" + "\\" + "'" + "'") + "'";
              };
              let real = String(command[0].$to_s()),
                argv0 = String(command[1].$to_s());
              cmd = ['/bin/sh', '-c',
                'exec -a ' + sq(argv0) + ' ' + sq(real) + ' "$@"', '_']
                .concat(cmd.map(function (a) { return a.$to_s(); }));
              args = null;
            } else {
              args = cmd.map(function (a) { return a.$to_s(); });
              cmd = String(command.$to_s());
            }
          }
          if (cmd === '-') $raise(Opal.NotImplementedError, "popen with fork '-' is not available");
          mode = truthy(mode) ? $coerce_to_or_raise(mode, Opal.String, "to_str") : 'r';
          js_opts.shell = true;
          if (opts['$key?']('close_others')) {
            // node's spawn never inherits fds beyond stdio to the child,
            // the close_others: true behaviour (see the spawn opts seam)
            Opal.check_spawn_bool_opt('close_others', $hash_get(opts, 'close_others'));
          }
          if (opts['$key?']('unsetenv_others')) {
            Opal.check_spawn_bool_opt('unsetenv_others', $hash_get(opts, 'unsetenv_others'));
            // a given env hash still joins (the array form sets it above);
            // an explicit empty env keeps the process seam from backfilling
            if ($hash_get(opts, 'unsetenv_others')) js_opts.env = js_opts.env || {};
          }
          if (opts['$key?']('chdir')) {
            // coerce_to_or_nil answers Opal nil (JS-truthy!), so the fallback
            // must test truthiness, and the path may be a boxed String whose
            // String()/toString are empty — read it with valueOf()
            let dir = $coerce_to_or_nil(opts['$[]']('chdir'), Opal.String, 'to_path');
            dir = truthy(dir) ? dir : $coerce_to_or_raise(opts['$[]']('chdir'), Opal.String, 'to_str');
            js_opts.cwd = String(dir.valueOf());
          }
          if (opts['$key?']('err')) {
            let err = $hash_get(opts, 'err');
            if (err.$$is_array && err[0] === 'child' && (err[1] === 'out' || err[1] === 1)) js_opts.err = 'out';
          }
          let res = $platform.io_popen(cmd.$$is_array ? cmd : cmd.toString(), args, mode.toString(), js_opts);
          let fd = res[0], pid = res[1];
          let io = self.$new(fd, mode, opts);
          io.pid = pid;
          io.pipe = true;
          if (block === nil) return io;
          try {
            return block(io);
          } finally {
            io.$close();
          }
        }
      end
    else
      alias popen __not_implemented__
    end

    def read(path, length = nil, offset = 0, **opts)
      # Opens the stream, reads and returns some or all of its content, and closes the stream;
      # returns nil if no bytes were read.
      `common_read(path, length, offset, opts, false)`
    end

    if `$platform.io_open_path`
      def readlines(path, sep = $/, limit = nil, **opts)
        # Returns an array of all lines read from the stream.
        %x{
          path = $coerce_to_or_raise(path, Opal.String, "to_path");

          if (sep['$is_a?'](Opal.Integer) && is_nil(limit)) {
            limit = sep;
            sep = $gvars['/'] ?? nil;
          }
          if (!is_nil(sep)) sep = $coerce_to_or_raise(sep, Opal.String, "to_str");

          if (truthy(limit)) {
            limit = $coerce_to_or_raise(limit, Opal.Integer, "to_int");
            if (limit < 0) {
              limit = nil;
            } else if (limit === 0) {
              $raise(Opal.ArgumentError, 'limit must be greater than 0');
            }
          }

          let io;
          try {
            let mode = opts['$delete']('mode');
            mode = truthy(mode) ? mode.split(':')[0] : 'r';
            let flags = Opal.mode_to_flags(mode);
            let fd = $platform.io_open_path(path.toString(), flags);
            let chomp = opts['$delete']('chomp');
            opts['$[]=']('path', path);
            io = Opal.IO.$new(fd, mode, opts);
            return io.$readlines(sep, limit, $hash_new('chomp', chomp));
          } finally {
            if (io) io.$close();
          }
        }
      end
    else
      alias readlines __not_implemented__
    end

    # Invokes system call select(2), which monitors multiple file descriptors,
    # waiting until one or more of the file descriptors becomes ready for some class of I/O operation.
    alias select __not_implemented__

    if `$platform.io_open_path`
      def sysopen(path, mode = nil, perm = nil)
        # Opens the file at the given path with the given mode and permissions; returns the integer file descriptor.
        %x{
          path = $coerce_to_or_raise(path, Opal.String, "to_path");
          mode = truthy(mode) ? mode.split(':')[0] : 'r';
          if (is_nil(perm)) perm = 0o666;
          let flags = Opal.mode_to_flags(mode);
          return $platform.io_open_path(path.toString(), flags, perm);
        }
      end
    else
      alias sysopen __not_implemented__
    end

    def try_convert(object)
      # Attempts to convert object into an IO object via method to_io; returns the new IO object if successful, or nil otherwise:
      `$coerce_to_or_nil(object, #{::IO}, "to_io")`
    end

    if `$platform.io_open_path`
      def write(path, data, offset = nil, **opts)
        # Opens the stream, writes the given data to it, and closes the stream; returns the number of bytes written.
        `common_write(path, data, offset, opts, false)`
      end
    else
      alias write __not_implemented__
    end
  end

  def initialize(fd, mode = nil, opts = {}, &blk)
    # Creates and returns a new IO object (file stream) from a file descriptor.
    # flags should be mode
    %x{
      // (CRuby's io_initialize warns and ignores a block: IO.new is not the
      // block-taking constructor, IO.open is; the warning names the class)
      if (blk !== nil && blk !== undefined) {
        let cname = self.$class().$name() || 'IO';
        $gvars['stderr'].$puts('warning: ' + cname + '::new() does not take block; use ' + cname + '::open() instead');
      }
      if (!opts.$$is_hash) $raise(Opal.ArgumentError, 'opts must be a Hash');
      if (mode.$$is_hash) {
        opts = mode;
        mode = nil;
      }

      self.autoclose = truthy(opts['$fetch']('autoclose', true));
      self.buffer = #{::IO::Buffer}.$new();
      fd = $coerce_to_or_raise(fd, Opal.Integer, "to_int");
      if (fd < 0) $raise(#{::Errno::EBADF});
      self.fd = fd;
      self.close_on_exec = self.fd > 2;
      self.sync = self.fd === 2;
      self.nonblock = false;
      self.buffered_w = nil;
      self.lineno = 0;
      self.pos = 0;

      self.path = $hash_get(opts, 'path');
      if (self.path === undefined) self.path = nil;

      let flags = $hash_get(opts, 'flags');
      flags = is_nil(flags) ? 0 : flags;
      let arg_mode = mode;
      let ext_enc = nil, int_enc = nil, textmode = nil;
      self.binmode = nil;
      mode = nil;

      for (let m of [arg_mode, $hash_get(opts, 'mode')]) {
        if (!is_nil(m)) {
          if (!is_nil(mode)) $raise(Opal.ArgumentError, 'mode given multiple times');
          let mcoerced = $coerce_to_or_nil(m, Opal.String, "to_str");
          m = (mcoerced !== nil) ? mcoerced : m;
          if (m.$$is_string) {
            if (m.includes(':')) {
              let parts = m.split(':');
              m = parts[0];
              ext_enc = parts[1] ?? nil;
              int_enc = parts[2] ?? nil;
            }
            if (m === '') $raise(Opal.ArgumentError, 'mode is a empty string');
            self.binmode = m.includes('b');
            textmode = m.includes('t'); // only used for args checking
            if ((truthy(self.binmode) || truthy(textmode)) && (opts['$key?']('binmode') || opts['$key?']('textmode'))) {
              $raise(Opal.ArgumentError, 'mode given multiple times');
            }
            mode = m;
            flags |= Opal.mode_to_flags(mode);
          } else {
            flags |= $coerce_to_or_raise(m, Opal.Integer, "to_int");
          }
        }
      }

      if (!truthy(self.binmode)) self.binmode = truthy($hash_get(opts, 'binmode'));
      if (!truthy(textmode)) textmode = truthy($hash_get(opts, 'textmode'));

      if (truthy(self.binmode) && truthy(textmode)) $raise(Opal.ArgumentError, 'choose either binmode or textmode');

      const fc = Opal.File.Constants;
      if ((flags & fc.RDWR) === fc.RDWR) {
        self.opened = 'duplex';
      } else if ((flags & fc.WRONLY) === fc.WRONLY) {
        self.opened = 'write';
        self.closed = 'read';
      } else {
        self.opened = 'read';
        self.closed = 'write';
      }
      // (a mode-less IO.new(fd) takes the descriptor's real access mode,
      // as CRuby's io_setup does after F_GETFL: an fd inherited from a
      // spawn fd mapping or a dup serves the direction it was opened in.
      // node has no fcntl; /proc/self/fdinfo answers the same mode.)
      if (is_nil(arg_mode) && flags === 0 && typeof $platform.fd_flags === 'function') {
        const have = $platform.fd_flags(fd);
        if (have != null) {
          const acc = have & 3; // O_RDONLY 0, O_WRONLY 1, O_RDWR 2
          if (acc === 1) {
            self.opened = 'write';
            self.closed = 'read';
          } else if (acc === 2) {
            self.opened = 'duplex';
            self.closed = nil;
          }
        }
      }
      self.flags = flags; // need to store flags for #reopen

      // (node has no fcntl(2); /proc/self/fdinfo answers the access mode of
      // a descriptor, which lets IO.new refuse a mode the fd cannot serve,
      // as CRuby's F_GETFL check does. The check belongs to an explicit
      // mode: CRuby's mode-less IO.new(fd) never consults F_GETFL.)
      if (!is_nil(arg_mode) && typeof $platform.fd_flags === 'function') {
        const have = $platform.fd_flags(fd);
        if (have != null) {
          const acc = have & 3; // O_RDONLY 0, O_WRONLY 1, O_RDWR 2
          if (self.opened === 'read' && acc === 1) $raise(#{::Errno::EINVAL});
          if (self.opened === 'write' && acc === 0) $raise(#{::Errno::EINVAL});
        }
      }

      if (!is_nil(ext_enc) && (opts['$key?']('encoding') || opts['$key?']('external_encoding') || opts['$key?']('internal_encoding'))) {
        // (CRuby refuses any of the three encoding options next to a mode
        // string that carries an encoding, even the internal one)
        $raise(Opal.ArgumentError, 'encoding specified twice');
      }

      if (is_nil(ext_enc)) {
        ext_enc = $hash_get(opts, 'external_encoding');
        if (opts['$key?']('encoding')) {
          // (CRuby echoes the option as given: the raw String, the Encoding's
          // name for an Encoding object - not an upcased guess)
          let enc_opt = $hash_get(opts, 'encoding'),
            enc_label = (enc_opt !== nil && enc_opt.$$is_string) ? enc_opt : enc_opt.$to_s();
          if (opts['$key?']('external_encoding')) {
            $gvars['stderr'].$puts("warning: Ignoring encoding parameter '" + enc_label + "': external_encoding is used");
          } else if (opts['$key?']('internal_encoding')) {
            $gvars['stderr'].$puts("warning: Ignoring encoding parameter '" + enc_label + "': internal_encoding is used");
          } else {
            ext_enc = enc_opt;
          }
        }
        if (ext_enc === undefined) ext_enc = nil;
      }

      let enc_def_ext = #{::Encoding.default_external};
      let enc_def_int = #{::Encoding.default_internal};

      let use_bom = false;

      if (!is_nil(ext_enc) && !ext_enc['$is_a?'](Opal.Encoding)) {
        ext_enc = $coerce_to_or_raise(ext_enc, Opal.String, "to_str");
        if (ext_enc.includes(':')) {
          let parts = ext_enc.split(':');
          ext_enc = parts[0];
          int_enc = parts[1] ?? nil;
        }
        if (/^bom\|/i.test(ext_enc)) {
          use_bom = true;
          ext_enc = ext_enc.slice(4);
        }
        if (String(ext_enc) === '-') {
          // A '-' in a mode like "r:UTF-8:-" asks for no encoding of its
          // own; CRuby warns that the encoding is unsupported and ignores it.
          $gvars['stderr'].$puts('warning: Unsupported encoding - ignored');
          ext_enc = nil;
        } else {
          ext_enc = Opal.Encoding.$find(ext_enc);
        }
      }

      if (opts['$key?']('internal_encoding')) {
        if (!is_nil(int_enc)) $raise(Opal.ArgumentError, 'internal encoding given multiple times');
        int_enc = $hash_get(opts, 'internal_encoding');
      }

      if (use_bom) self.$set_encoding_by_bom();

      if (is_nil(self.ext_enc)) {
        // (an internal encoding in play - named or defaulted - pins the
        // external default to the creation value; otherwise the stream
        // follows later Encoding.default_external changes. An encoding
        // option also beats binmode's BINARY external: CRuby's rb_io_set_encoding
        // takes the default instead, as for_fd(fd, 'rb', internal_encoding:)
        // answering UTF-8/IBM866 shows.)
        let enc_opt_given = opts['$key?']('encoding') || opts['$key?']('external_encoding') ||
          opts['$key?']('internal_encoding');
        self.ext_enc = (!is_nil(ext_enc) || (is_nil(enc_def_int) && is_nil(int_enc) && mode === 'r')) ? ext_enc
          : (self.binmode && !enc_opt_given) ? #{::Encoding::BINARY}
          : (is_nil(enc_def_int) && is_nil(int_enc)) ? nil
          : enc_def_ext;
      }

      if (!is_nil(int_enc) && !int_enc['$is_a?'](Opal.Encoding)) {
        int_enc = $coerce_to_or_raise(int_enc, Opal.String, "to_str");
        // The dash of a "r:UTF-8:-" mode asks for no transcoding, and it can
        // arrive as a boxed String (String#split boxes), so the comparison
        // goes by value and the dash becomes no internal encoding at all.
        if (String(int_enc) === '-') int_enc = nil;
        else int_enc = Opal.Encoding.$find(int_enc);
      }
      // (a BINARY external encoding switches transcoding off entirely - even
      // a named internal one is dropped, as CRuby's rb_enc_path_check does)
      self.int_enc = (!is_nil(int_enc) && (int_enc === '-' || int_enc === self.ext_enc)) ? nil
        : self.ext_enc === #{::Encoding::BINARY} ? nil
        : !is_nil(int_enc) ? int_enc
        : enc_def_ext === enc_def_int ? nil
        : enc_def_int;

      let nl = $hash_get(opts, 'newline');
      if (!is_nil(nl) && self.binmode) $raise(Opal.ArgumentError, 'newline decorator with binary mode');
      self.write_lsep = nl === 'cr' ? '\r' : (nl === 'crlf' ? '\r\n' : '\n');
      self.write_nl = nl === 'cr' ? 'cr' : nl === 'crlf' ? 'crlf' : nl === 'lf' ? 'lf' : null;

      if (self.fd != null) { // fd 0 is falsy: $stdin must run this too
        let r = $to_ary($platform.io_open(self.fd, self.flags));
        self.tty = r[0] ?? nil;
        self.pipe = r[1] ?? nil;
        self.file = r[2] ?? nil;
        // (CRuby's pipe fds carry O_NONBLOCK from pipe(2), so IO#nonblock?
        // answers true for both ends of IO.pipe by default. The ivar is
        // written through the io/nonblock setter, whose reader arrives with
        // that file - before it loads the flag simply sits unread.)
        // (CRuby's pipe fds are created unbuffered: IO#sync answers true for
        // both ends of IO.pipe, so IO#write delivers them straight away.
        // Only real pipe(2) fds: io_open marks a non-tty std stream as a
        // "pipe" too, and $stdin/$stdout keep CRuby's sync=false there.)
        if (truthy(self.pipe) && self.fd > 2) {
          self.sync = true;
          self.nonblock = true;
          // (the platform's pipe emulation carries the same flag: only an
          // O_NONBLOCK fd answers the short write(2), as io_write reads it)
          let pp = $platform.pipes && $platform.pipes[self.fd];
          if (pp) pp.nonblock = true;
        }
        // (an IO.popen stream: close_write half-closes its write end)
        if (r[3] === 'spawn') self.spawn_pipe = true;
      }
      return nil;
    }
  end

  def <<(object)
    # Writes the given object to self, which must be opened for writing (see Access Modes);
    # returns self; if object is not a string, it is converted via method to_s:
    write(object)
    self
  end

  def advise(advice, offset = 0, len = 0)
    # Invokes Posix system call posix_fadvise(2), which announces an intention to access
    # data from the current file in a particular manner.
    `check_open(self)`
    raise(TypeError, 'advice must be a Symbol') unless advice.is_a?(::Symbol)
    offset = `$coerce_to_or_raise(offset, Opal.Integer, "to_int")`
    len = `$coerce_to_or_raise(len, Opal.Integer, "to_int")`
    # (posix_fadvise's off_t is a signed long: CRuby's rb_big2long refuses a
    # bignum outside it)
    for v in [offset, len]
      raise RangeError, "bignum too big to convert into 'long'" if v >= 2**63 || v < -(2**63)
    end
    raise NotImplementedError, "Unsupported advice: :#{advice}" unless %i[dontneed noreuse normal random sequential willneed wontneed].include?(advice)
    # just a noop here until engines provide APIs accordingly
    nil
  end

  def autoclose=(bool)
    # Sets auto-close flag.
    raise IOError, 'closed stream' if closed?
    @autoclose = !!bool
  end

  def autoclose?
    # Returns true if the underlying file descriptor of ios will be closed at its finalization or at calling close,
    # otherwise false.
    raise IOError, 'closed stream' if closed?
    @autoclose
  end

  def binmode
    # Sets the stream’s data mode as binary
    `check_open(self)`
    @ext_enc = ::Encoding::BINARY
    @int_enc = nil
    @binmode = true
    self
  end

  def binmode?
    # Returns true if the stream is on binary mode, false otherwise.
    `check_open(self)`
    @binmode
  end

  def close
    # Closes the stream for both reading and writing if open for either or both; returns nil.
    %x{
      if (self['$closed?']()) return nil;
      // (CRuby's io_close flushes the userspace buffer before the fd goes:
      // a closed pipe reading end answers EPIPE here, as its write(2) does)
      close_finalize(self);
      if (Opal.io_keep_on_exec) Opal.io_keep_on_exec.delete(self.fd);
      let status = (self.fd && truthy(self.autoclose)) ? $platform.io_close(self.fd) : nil;
      if (status !== null && status !== nil && status !== undefined) {
        // must have been a #popen: the seam answers a Status-shaped object
        // (exit code + EXITED flag, or signal + SIGNALED)
        Opal.gvar_set_child_status(#{::Process::Status}.$new(status, self.pid ?? nil));
      }
      self.closed = 'both';
      self.pid = nil;
      return nil;
    }
  end

  def close_on_exec=(bool)
    # Sets a close-on-exec flag. Opal's fds all carry CLOEXEC at the OS
    # level (node's default), so the spawn side reads this registry to
    # decide what close_others: false must carry into the child.
    raise ::IOError if closed?
    keep = !bool
    %x{
      Opal.io_keep_on_exec ||= new Set();
      if (#{keep}) Opal.io_keep_on_exec.add(self.fd);
      else Opal.io_keep_on_exec.delete(self.fd);
    }
    @close_on_exec = !!bool
  end

  def close_on_exec?
    # Returns true if the stream will be closed on exec, false otherwise.
    raise ::IOError if closed?
    @close_on_exec
  end

  def close_read
    # Closes the stream for reading if open for reading; returns nil
    raise ::IOError if @opened == :write
    return if @closed == :read || closed?
    return close if @closed == :write || @opened == :read
    @closed = :read
    nil
  end

  def close_write
    # Closes the write side; pipes are half-closed, readable regular
    # streams refuse with an IOError, write-only ones close fully; nil.
    %x{
      if (self['$closed?']()) return nil;
      // (a plain read-mode stream also carries closed === 'write', and must
      // still reach the refusals below; only duplex/write halves are no-ops)
      if (self.closed === 'write' && self.opened !== 'read') return nil;
      if (self.closed === 'read') return self.$close();
      if (truthy(self.pipe)) {
        if (self.opened === 'read') return nil;
        if (self.opened === 'duplex') {
          self.$flush();
          // (a popen stream really shuts its write end - the child sees EOF -
          // and its output can be read afterwards; an emulated IO.pipe half
          // only gets the Ruby-side marker)
          if (truthy(self.spawn_pipe))
            $platform.io_half_close_write(self.fd);
          self.closed = 'write';
          return nil;
        }
        return self.$close();
      }
      if (self.opened === 'read' || self.opened === 'duplex')
        $raise(Opal.IOError, 'closing non-duplex IO for writing');
      self.$flush();
      return self.$close();
    }
    nil
  end

  def closed?
    # Returns true if the stream is closed for both reading and writing, false otherwise.
    @closed == :both
  end

  def each(sep = $/, limit = nil, opts = :io_line_omitted_opts, chomp: false, &block)
    # Calls the block with each remaining line read from the stream; returns self.
    %x{
      // (same CRuby arity/options model as #gets)
      if (opts !== 'io_line_omitted_opts') {
        if (!opts.$$is_hash)
          $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 0..2)');
        if (opts['$key?']('chomp')) chomp = $hash_get(opts, 'chomp');
      }
      if (limit.$$is_hash) {
        if (limit['$key?']('chomp')) chomp = $hash_get(limit, 'chomp');
        limit = nil;
      }
    }
    return enum_for(:each, sep, limit, chomp: chomp) unless block_given?
    %x{
      if (!is_nil(sep) && limit === nil && sep['$is_a?'](Opal.Numeric)) {
        limit = sep;
        sep = $gvars['/'] ?? nil;
      }
      if (limit !== nil && limit !== false && limit < 1) {
        // (CRuby names the entry method here - "invalid limit: 0 for each_line" -
        // but an alias shares one compiled body, so the slot name is all we have)
        $raise(Opal.ArgumentError, 'invalid limit: ' + limit + ' for each');
      }

      let global_last_line = $gvars['_'];

      let got_text = false, line;
      while ((line = self.$gets(sep, limit, $hash_new('chomp', chomp))) !== nil) {
        if (!got_text && sep === '' && /^\n+$/.test(line)) continue;
        got_text = true;
        $yield1(block, line);
      }

      $gvars['_'] = global_last_line;
      return self;
    }
  end

  def each_byte(&block)
    # Calls the given block with each byte (0..255) in the stream; returns self.
    return enum_for :each_byte unless block_given?
    %x{
      let byte;
      while ((byte = self.$getbyte()) !== nil) {
        $yield1(block, byte);
      }
      return self;
    }
  end

  def each_char(&block)
    # Calls the given block with each character in the stream; returns self.
    return enum_for :each_char unless block_given?
    %x{
      let chr;
      while ((chr = self.$getc()) !== nil) {
        $yield1(block, chr);
      }
      return self;
    }
  end

  def each_codepoint(&block)
    # Calls the given block with each codepoint in the stream; returns self
    return enum_for :each_codepoint unless block_given?
    %x{
      let chr;
      while ((chr = self.$getc()) !== nil) {
        $yield1(block, chr.$ord());
      }
      return self;
    }
  end

  alias each_line each

  if `$platform.io_pipe_eof`
    def eof
      # Returns true if the stream is positioned at its end, false otherwise;
      %x{
        check_readable(self);
        if (unget_has(self)) return false;
        if (truthy(self.file)) return self.$stat().$size() <= self.pos;
        if (truthy(self.pipe)) return $platform.io_pipe_eof(self.fd);
        return false;
      }
    end
    alias eof? eof
  else
    alias eof __not_implemented__
  end

  alias eof? eof

  def external_encoding
    # Returns the Encoding object that represents the encoding of the stream,
    # or nil if the stream is in write mode and no encoding is specified.
    return @ext_enc if @opened != :read
    @ext_enc || ::Encoding.default_external
  end

  def fcntl(integer_cmd, argument = nil)
    # Invokes Posix system call fcntl(2), which provides a mechanism for issuing low-level commands to
    # control or query a file-oriented I/O stream. Arguments and results are platform dependent.
    `check_open(self)`
    case integer_cmd
    when 1
      flags = 0
      flags |= 1 if close_on_exec?
      return flags
    end
    -1
  end

  if `$platform.io_fdatasync`
    def fdatasync
      # Immediately writes to disk all data buffered in the stream, via the operating system’s: fdatasync(2),
      # if supported, otherwise via fsync(2), if supported; otherwise raises an exception.
      `check_open(self)`
      `$platform.io_fdatasync(self.fd)`
      0
    end
  else
    alias fdatasync __not_implemented__
  end

  def fileno
    # Returns the integer file descriptor for the stream.
    `check_open(self)`
    @fd
  end

  def flush
    # Flushes data buffered in self to the operating system
    # (but does not necessarily flush data buffered in the operating system)
    %x{
      check_open(self);
      // (a failed fflush keeps the buffer, C's semantics: the next flush or
      // close retries the delivery and raises again)
      flush_pending(self, true);
      // (CRuby's io_reset re-reads the ungot bytes past the file end and
      // drops them; the buffered marker goes with the read buffer)
      self.unget = nil;
      self.buffered = nil;
      self.buffered_w = nil;
    }
    self
  end

  if `$platform.io_fsync`
    def fsync
      # Immediately writes to disk all data buffered in the stream, via the operating system’s fsync(2).
      # Raises an exception if the operating system does not support fsync(2).
      `check_open(self)`
      `$platform.io_fsync(self.fd)`
      0
    end
  else
    alias fsync __not_implemented__
  end

  if `$platform.io_read`
    def getbyte
      # Reads and returns the next byte (in range 0..255) from the stream; returns nil if already at end-of-stream.
      %x{
        check_readable(self);
        // (a read follows the buffered IO#write bytes, as CRuby's does)
        flush_pending(self);
        if (self.$eof()) return nil;
        let u = self.unget;
        if (u !== undefined && u !== nil && u.length > 0) {
          self.pos += 1;
          return u.shift();
        }
        let bytes_read = $platform.io_read(self.fd, self.buffer, 0, self.pos, 1, self.file);
        self.pos += bytes_read;
        // (CRuby's getbyte refills a whole chunk: the stream is flagged for
        // sysread/sysseek whenever bytes remain past the one consumed)
        if (truthy(self.file)) self.buffered = self.$stat().$size() > self.pos || undefined;
        if (bytes_read > 0) return self.buffer.data_view.getUint8(0);
        return nil;
      }
    end
  else
    alias getbyte __not_implemented__
  end

  if `$platform.io_read`
    def getc
      # Reads and returns the next 1-character string from the stream; returns nil if already at end-of-stream.
      %x{
        check_readable(self);
        // (a read follows the buffered IO#write bytes, as CRuby's does)
        flush_pending(self);
        if (self.$eof()) return nil;

        // pending ungetc/ungetbyte bytes start the buffer; the file region
        // (read from self.pos once the pending bytes moved the position up)
        // follows them, so one character may span both.
        let u = self.unget;
        let un = (u === undefined || u === nil) ? 0 : u.length;
        if (self.buffer.$size() < 16 + un) self.buffer.$resize(16 + un);
        let dv = self.buffer.data_view;
        for (let i = 0; i < un; i++) dv.setUint8(i, u[i]);
        if (un > 0) { self.unget = nil; self.pos += un; }

        // allow for multi byte characters with up to 16 bytes
        let bytes_read = un < 16
          ? $platform.io_read(self.fd, self.buffer, un, self.pos, 16 - un, self.file)
          : 0;
        if (un + bytes_read < 1) {
          if (un > 0) { self.unget = u; self.pos -= un; }
          return nil;
        }
        let cenc = !is_nil(self.ext_enc) ? self.ext_enc : #{::Encoding.default_external};
        let chr = self.buffer.$get_raw_string(0, un + bytes_read, cenc, false);
        chr = chr[0]; // the first one should be valid
        chr = $str(chr.valueOf(), cenc); // (indexing dropped the stream's
        // encoding tag; put it back so the bytesize below counts the
        // character's bytes in the stream's encoding, not the UTF-8 ones)
        let consumed = chr.$bytesize();
        self.pos += consumed - un;
        // (CRuby's getc reads a whole chunk and flags the stream when the
        // buffer keeps bytes past the character; the chunk window here is
        // the 16 bytes this call filled)
        if (consumed < un + bytes_read) self.buffered = true;
        if (consumed < un + bytes_read && !truthy(self.file)) {
          // a pipe (or tty) cannot be re-read at an earlier position like a
          // file: the bytes getc over-read must stay pending, as CRuby's
          // stdio buffer keeps them
          let rest = [];
          for (let j = consumed; j < un + bytes_read; j++) rest.push(dv.getUint8(j));
          unget_push(self, rest);
        } else if (consumed < un) {
          // the character took only part of the pending bytes: they stay pending
          let rest = [];
          for (let i = consumed; i < un; i++) rest.push(dv.getUint8(i));
          unget_push(self, rest);
        }
        return chr;
      }
    end
  else
    alias getc __not_implemented__
  end

  if `$platform.io_read`
    def gets(sep = $/, limit = nil, opts = :io_line_omitted_opts, chomp: false)
      # Reads and returns the next line from the stream; assigns the return value to $_.
      # (CRuby's get_line rejects a third *positional* argument but accepts an
      # options Hash in the second slot; Opal delivers trailing keyword
      # arguments through that same slot, so only non-Hash forms can be
      # refused and a Hash in the limit slot still parses as options.)
      %x{
        if (opts !== 'io_line_omitted_opts') {
          if (!opts.$$is_hash)
            $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 0..2)');
          if (opts['$key?']('chomp')) chomp = $hash_get(opts, 'chomp');
        }
        if (limit.$$is_hash) {
          if (limit['$key?']('chomp')) chomp = $hash_get(limit, 'chomp');
          limit = nil;
        }
        try {
          check_readable(self);
          // (CRuby's stdio pushes the buffered IO#write bytes through before
          // reading the same stream, so a buffered write is visible here)
          flush_pending(self);
          if (self.$eof()) return ($gvars['_'] = nil);

          let paragraph_mode = false;

          if (!is_nil(sep)) {
            if (sep.$$is_string) {
              if (sep === '') {
                sep = $gvars['/'] ?? nil;
                paragraph_mode = true;
              }
            } else if (limit === nil && !(sep['$respond_to?']('to_str'))) {
              // (CRuby takes the to_int/limit path only when the object is
              // not string-like; a to_str object is converted and used as a
              // separator even when it also answers to_int)
              try {
                limit = $coerce_to_or_raise(sep, Opal.Integer, "to_int");
                sep = $gvars['/'] ?? nil;
              } catch (e) {
                $pop_exception(e);
                sep = $coerce_to_or_raise(sep, Opal.String, "to_str");
                if (sep === '') {
                  sep = $gvars['/'] ?? nil;
                  paragraph_mode = true;
                }
              }
            } else {
              sep = $coerce_to_or_raise(sep, Opal.String, "to_str");
              if (sep === '') {
                sep = $gvars['/'] ?? nil;
                paragraph_mode = true;
              }
            }
          }

          limit = (limit === nil) ? Infinity : $coerce_to_or_raise(limit, Opal.Integer, "to_int");
          // (CRuby runs a real limit through rb_big2long before using it as a
          // byte count; the Infinity sentinel must stay exempt)
          if (Number.isFinite(limit) && (limit >= Math.pow(2, 63) || limit < -Math.pow(2, 63)))
            $raise(Opal.RangeError, "bignum too big to convert into 'long'");
          if (limit < 0) {
            limit = Infinity;
          } else if (limit === 0) {
            return $str('', self.ext_enc);
          }

          // get separator as bytes in external encoding
          let sep_bytes = nil, sep_len = 0;
          if (!is_nil(sep)) {
            sep_bytes = $str(sep, self.ext_enc).$bytes();
            sep_len = sep_bytes.length;
          }

          // CRuby's ungetc/ungetbyte bytes come before the file data: move
          // them to the buffer head and count them as the first fill, so the
          // separator scan and the line see them. start_pos stays the logical
          // position (the drain moved self.pos over the pending bytes).
          let un = unget_drain(self, Infinity);

          let bytes_read = 0,
            total_bytes_read = 0,
            buffer_size = self.buffer.$size(),
            read_len = (self.tty || self.pipe) ? 1 : Math.min(limit, buffer_size),
            start_pos = self.pos - un,
            temp_pos = self.pos,
            sep_pos = 0,
            found_sep = false,
            i = 0,
            check_rn = (sep === '\n');

          // Read additional up to 16 bytes above limit into the buffer to
          // account for multi byte character combinations that may have been
          // cut off. These are only for @buffer.get_raw_string to be able to
          // return a valid string, so don't count these bytes later on.
          let real_read_len = (self.tty || self.pipe) ? 1 : Math.min(read_len + 16, buffer_size);

          let dv, line, pending_pass = un > 0;
          while (true) {
            // fill buffer
            dv = self.buffer.data_view;
            let filled_pending = pending_pass, scan_len;
            if (pending_pass) {
              // the pending bytes are already in the buffer head; they don't
              // come from the file, so temp_pos/bytes_read stay put
              pending_pass = false;
              scan_len = un;
              total_bytes_read += scan_len;
            } else {
              temp_pos += bytes_read;
              // the fill must fit the free buffer space (pending ungets hold
              // its head until the resize branch below grows it)
              let avail = self.buffer.$size() - total_bytes_read;
              scan_len = $platform.io_read(self.fd, self.buffer, total_bytes_read, temp_pos,
                real_read_len < avail ? real_read_len : avail, self.file);
              bytes_read = scan_len;
              if (bytes_read > read_len) bytes_read = read_len; // Don't count the extra 16 bytes
              scan_len = bytes_read;
              total_bytes_read += scan_len;
            }
            if (scan_len > 0) {
              // lets look for the separator bytes
              if (sep !== nil) {
                for (i = total_bytes_read - scan_len; i < total_bytes_read; i++) {
                  found_sep = is_sep(sep_bytes, sep_len, dv, i, check_rn);
                  if (found_sep) {
                    // chomp pos, end of text, beginning of separator
                    sep_pos = i;
                    // end of separator, maybe beginning of next separtor or text
                    i += sep_len;
                    if (check_rn && 13 === dv.getUint8(sep_pos) && 10 === dv.getUint8(i)) i++;
                    if (paragraph_mode) { // check for second separator
                      if (i < total_bytes_read && is_sep(sep_bytes, sep_len, dv, i, check_rn)) {
                        i += sep_len;
                        if (check_rn && 13 === dv.getUint8(sep_pos) && 10 === dv.getUint8(i)) i++;
                      } else {
                        found_sep = false;
                        // special case if a sep has been found at the end that is not a paragraph sep
                        if (i >= total_bytes_read) break;
                      }
                    }
                    if (found_sep) break;
                  }
                }
              } else {
                i = total_bytes_read;
              }
            }
            if (found_sep || (!filled_pending && bytes_read < read_len) || limit <= total_bytes_read) {
              // A pipe or tty at EOF reads 0 bytes where eof() cannot answer
              // (it is only exact for File and Opal's own Pipe objects), and
              // the loop would otherwise hand back an empty line: CRuby's
              // gets/readline answer nil at end of input.
              if (total_bytes_read === 0) return ($gvars['_'] = nil);
              let str_end = (found_sep && chomp !== nil && chomp !== false) ? sep_pos : i;
              let str_len = Math.min(limit, str_end);
              line = self.buffer.$get_raw_string(0, str_len, !is_nil(self.ext_enc) ? self.ext_enc : #{::Encoding.default_external}, true);
              if (paragraph_mode) {
                // skip additional empty paragraphs
                while (i < total_bytes_read && is_sep(sep_bytes, sep_len, dv, i)) { i += sep_len; }
              }
              self.pos = start_pos + ((limit === Infinity) ? i : Math.max(line.$bytesize(), i));
              // (CRuby's io_gets flags the stream when the buffer still holds
              // bytes past the line: sysread/sysseek refuse to skip them.
              // A line that ends exactly at the last byte read leaves none.)
              self.buffered = i < total_bytes_read || undefined;
              // drained bytes past the line's end go back on the pending stack
              let consumed = self.pos - start_pos;
              if (consumed < un) {
                let back = [];
                for (let j = consumed; j < un; j++) back.push(dv.getUint8(j));
                self.unget = back;
              }
              break;
            } else if (total_bytes_read === self.buffer.$size()) {
              // skip back a bit to correctly identify separator/paragraph across buffer border
              i -= sep_len;
              self.buffer.$resize(self.buffer.$size() + buffer_size);
            }
          }

          if (line !== nil) {
            if (!is_nil(self.int_enc)) {
              line.$force_encoding(self.int_enc);
            } else {
              let def_int = #{::Encoding.default_internal};
              if (def_int !== nil &&
                  (self.ext_enc !== #{::Encoding::BINARY} || #{::Encoding.default_external} !== #{::Encoding::BINARY})) {
                line.$force_encoding(def_int);
              }
            }

            self.lineno = self.lineno + 1;
          }

          $gvars['.'] = self.lineno;
          if (sep !== ' ') $gvars['_'] = line;
          return line;
        } finally {
          // shrink buffer to original size, freeing memory
          if (self.buffer.$size() !== DEFAULT_BUFFER_SIZE) self.buffer.$resize(DEFAULT_BUFFER_SIZE);
        }
      }
    end
  else
    alias gets __not_implemented__
  end

  if `$platform.io_open && $platform.io_open_path`
    def initialize_copy(other)
      `check_open(other)`

      # (CRuby's dup dup2's the descriptor. The emulation reopens the
      # stream's path - or /proc/self/fd/N when the path is not a real one
      # (the STD streams' '<STDOUT>', a tty), never with O_TRUNC/O_CREAT:
      # a dup must not truncate. Last resort: share the descriptor.)
      @fd = `dup_fd_of(self)` if path || !truthy(self.pipe)
      if @fd
        # io_open answers the same [tty, pipe, file] tuple initialize reads
        # (an x-string cannot sit on an assignment RHS, so mirror the
        # initialize body; self.tty/self.pipe/self.file are the ivars)
        %x{
          var r = $to_ary($platform.io_open(self.fd, self.flags));
          self.tty = r[0] ?? nil;
          self.pipe = r[1] ?? nil;
          self.file = r[2] ?? nil;
        }
      end

      @autoclose = true
      @close_on_exec = true
    end
  else
    alias initialize_copy __not_implemented__
  end

  def inspect
    # Returns a string representation of self.
    %x{
      let name = self.$class().$name(), label;
      if (self.path !== nil && self.path !== undefined)
        label = self.path + (self['$closed?']() ? ' (closed)' : '');
      else if (self['$closed?']()) label = '(closed)';
      else label = 'fd ' + self.fd;
      return '#<' + name + ':' + label + '>';
    }
  end

  def internal_encoding
    # Returns the Encoding object that represents the encoding of the internal string,
    # if conversion is specified, or nil otherwise.
    @int_enc
  end

  if `$platform.ioctl`
    def ioctl(integer_cmd, argument)
      # Invokes Posix system call ioctl(2), which issues a low-level command to an I/O device.
      %x{
        check_open(self);
        // (node offers no ioctl(2); the tty driver seams emulate the few
        // commands IRB needs, and any command on a non-tty answers ENOTTY,
        // exactly as ioctl(2) does)
        if (!truthy(self.tty)) $raise(#{::Errno::ENOTTY});
        if (typeof $platform.ioctl !== 'function') $raise(Opal.NotImplementedError);
        return $platform.ioctl(integer_cmd, argument);
      }
    end
  else
    alias ioctl __not_implemented__
  end

  def isatty
    # Returns true if the stream is associated with a terminal device (tty), false otherwise.
    `check_open(self)`
    @tty
  end

  def lineno
    # Returns the current line number for the stream.
    `check_readable(self)`
    @lineno
  end

  def lineno=(number)
    # Sets and returns the line number for the stream.
    %x{
      check_readable(self);
      if (!number['$is_a?'](Opal.Numeric)) number = $coerce_to_or_raise(number, Opal.Integer, "to_int");
      if (number['$is_a?'](Opal.Float)) number = number.$floor();
      // (CRuby stores lineno as a C int: outside it, NUM2INT raises)
      if (number > 2147483647 || number < -2147483648)
        $raise(Opal.RangeError, 'integer ' + number + ' too ' + (number > 0 ? 'big' : 'small') + " to convert to 'int'");
      self.lineno = number;
      return number;
    }
  end

  def path
    # Returns the path associated with the IO, or nil if there is no path associated with the IO.
    # It is not guaranteed that the path exists on the filesystem.
    `$str(self.path, self.path.$encoding())` if @path
  end

  def pathconf(p1)
    nil
  end

  def pid
    # Returns the process ID of a child process associated with the stream,
    # which will have been set by IO#popen, or nil if the stream was not created by IO#popen.
    `check_open(self)`
    @pid
  end

  def pos
    # Returns the current position (in bytes) in self
    `check_open(self)`
    # (CRuby's io_offset runs the unflushed write buffer through the fd
    # before the tell, so the answer already contains those bytes - and a
    # later flush/seek orders them at the new offset)
    `flush_pending(self)`
    @pos
  end

  def pos=(number)
    # Seeks to the given new_position (in bytes).
    %x{
      check_open(self);
      number = $coerce_to_or_raise(number, Opal.Integer, "to_int");
      // (CRuby's rb_big2long refuses anything outside the signed long range)
      if (number >= Math.pow(2, 63) || number < -Math.pow(2, 63))
        $raise(Opal.RangeError, "bignum too big to convert into 'long'");
      if (number < 0) $raise(#{::Errno::EINVAL}, 'position must be >= 0');
      // (CRuby's pos= runs the write buffer through first)
      flush_pending(self);
      self.$stat().$size();
      self.pos = number;
      self.unget = nil; // (a seek drops the pending ungetc bytes)
      return number;
    }
  end

  if `$platform.io_read`
    def pread(length, offset, out_string = nil)
      # Behaves like IO#readpartial, except that it:
      # - Reads at the given offset (in bytes).
      # - Disregards, and does not modify, the stream’s position (see Position).
      # - Bypasses any user space buffering in the stream.
      %x{
        if (out_string !== nil) {
          // requires mutable Strings
          $raise(Opal.NotImplementedError, 'out_string buffer is currently not supported');
        }

        try {
          check_readable(self);
          // (CRuby's pread runs the userspace write buffer through first -
          // a buffered IO#write is visible to it, at its own offset order)
          flush_pending(self);
          // coerce like CRuby: a non-numeric offset otherwise stringifies and
          // the read loop below spins forever on NaN comparisons
          if (length !== nil) length = $coerce_to_or_raise(length, Opal.Integer, 'to_int');
          offset = $coerce_to_or_raise(offset, Opal.Integer, 'to_int');
          if (length !== nil && length < 0) $raise(Opal.ArgumentError, 'invalid length');

          let enc = #{::Encoding::BINARY};
          if (length === 0) return $str('', enc);

          // the true limit will be the smaller of:
          // - max JS String size, which is Number.MAX_SAFE_INTEGER
          // - max ArrayBuffer size, which is implementation dependend
          let read_end = length === nil ? Infinity : offset + length,
            read_len = self.buffer.$size(),
            bytes_read = 0,
            total_bytes_read = 0;
          while (offset < read_end) {
            if ((offset + read_len) > read_end) read_len = read_end - offset;
            let s = self.buffer.$size();
            if (s < (total_bytes_read + read_len)) self.buffer.$resize(s + read_len);
            bytes_read = $platform.io_read(self.fd, self.buffer, total_bytes_read, offset, read_len, self.file);
            total_bytes_read += bytes_read;
            offset += bytes_read;
            if (bytes_read < read_len) $raise(Opal.EOFError);
          }
          if (bytes_read === 0) return $str('', enc);
          return self.buffer.$get_raw_string(0, total_bytes_read, enc, false);
        } finally {
          // shrink buffer to original size, freeing memory
          if (self.buffer.$size() !== DEFAULT_BUFFER_SIZE) self.buffer.$resize(DEFAULT_BUFFER_SIZE);
        }
      }
    end
  else
    alias pread __not_implemented__
  end

  def print(*objects)
    # Writes the given objects to the stream; returns nil. Appends the output record
    # separator $OUTPUT_RECORD_SEPARATOR ($\), if it is not nil. CRuby's
    # rb_io_print: one #write send per object, $, ($OUTPUT_FIELD_SEPARATOR)
    # as its own send between them when set (with the "$, is set to non-nil
    # value" deprecation), and $\ as one trailing send.
    %x{
      check_writable(self);
      // (rb_lastline_get: an unset $_ reads as nil)
      if (objects.length === 0) objects = [$gvars['_'] ?? nil];
      if (objects.length > 1 && !is_nil($gvars[','])) {
        var W = Opal.Warning;
        if (W && W['$[]']('deprecated') === true) W.$warn('$, is set to non-nil value\n');
      }
      for (let idx = 0; idx < objects.length; idx++) {
        if (!is_nil($gvars[',']) && idx > 0) self.$write($gvars[',']);
        self.$write(objects[idx]);
      }
      if (!is_nil($gvars['\\'])) self.$write($gvars['\\']);
      return nil;
    }
  end

  def printf(format_string, *objects)
    # Formats and writes objects to the stream.
    `check_writable(self)`
    write format(format_string, *objects)
    nil
  end

  def putc(object)
    `check_open(self)`
    c = if object.is_a?(::String)
          object[0]
        else
          raise(TypeError, 'object of wrong type') unless object.respond_to?(:to_int)
          obj = object.to_int
          code = `obj & 0xff`
          code.chr
        end
    write c
    object
  end

  def puts(*args)
    # Writes the given objects to the stream, which must be open for writing; returns nil.
    # Writes a newline after each that does not already end with a newline sequence.
    # If called without arguments, writes a newline.
    %x{
      check_writable(self);
      if (args.length === 0) {
        // (puts appends the plain newline; the text-mode write translates it)
        self.$write('\n');
        return nil;
      }
      // CRuby's rb_io_writev: a line and its newline go out as one #write
      // send, except when #write takes exactly one argument - then they are
      // separate sends (with the "outdated interface" deprecation under
      // $VERBOSE, unless the stream is $stderr).
      var writev = function (parts) {
        if (parts.length === 1) { self.$write(parts[0]); return; }
        var w = self['$write'];
        var arity = w.$$arity !== undefined ? w.$$arity : w.length;
        if (arity === 1) {
          // (rb_io_writev's deprecation: needs $VERBOSE *and* the
          // :deprecated category, and stays quiet for $stderr)
          if (self !== $gvars.stderr && truthy($gvars.VERBOSE)) {
            var W = Opal.Warning;
            if (W && W['$[]']('deprecated') === true)
              W.$warn(self.$class().$to_s() +
                '#write is outdated interface which accepts just one argument\n');
          }
          for (var k = 0; k < parts.length; k++) self.$write(parts[k]);
        } else {
          self.$write.apply(self, parts);
        }
      };
      for (let arg of args) {
        // (CRuby's puts SENDS to_ary to every non-String argument - a plain
        // object's NoMethodError is swallowed, a method_missing-based object
        // still receives the call)
        if (!arg.$$is_string) {
          let ary;
          try { ary = $send(arg, 'to_ary', [], null); }
          catch (e) { $pop_exception(e); ary = nil; }
          if (ary != null && ary !== nil && ary.$$is_array) arg = ary;
        }
        if (arg.$$is_array) {
          if (arg.length !== 0) {
            let flat;
            try { flat = arg.$flatten(); } catch (e) { $pop_exception(e); flat = arg; }
            for (let a of flat) {
              if (a['$=='](arg)) writev(['[...]', '\n']);
              else self.$puts(a);
            }
          }
        } else {
          // (to_s is called, and whatever it answers that is not a String
          // gives way to CRuby's any_to_s: '#<Class:0x...>')
          let line = arg.$to_s();
          if (!(line != null && (line.$$is_string || typeof line === 'string')))
            line = Opal.$inspect(arg).split(' ')[0] + '>';
          if (line === '') writev(['\n']);
          else if (line.endsWith('\n')) writev([line]);
          else writev([line, '\n']);
        }
      }
      return nil;
    }
  end

  def pwrite(object, offset)
    # Behaves like IO#write, except that it:
    # Writes at the given offset (in bytes).
    # Disregards, and does not modify, the stream’s position (see Position).
    # Bypasses any user space buffering in the stream.
    %x{
      check_writable(self);
      offset = $coerce_to_or_raise(offset, Opal.Integer, 'to_int');
      let string = $coerce_to_or_raise(object, Opal.String, "to_s");
      let total_wsize = 0;
      let ext_enc;
      if (!is_nil(self.ext_enc)) {
        ext_enc = self.ext_enc;
      } else if (truthy(self.binmode)) { // || string.binary_encoding == ::Encoding::BINARY
        ext_enc = string.$binary_encoding();
      } else {
        ext_enc = #{::Encoding.default_external};
      }
      if (offset > 0) {
        let fsz = self.$stat().$size();
        if (fsz < offset) {
          let s_dif = offset - fsz;
          let e_buf = #{::IO::Buffer}.$new(s_dif);
          total_wsize = $platform.io_write(self.fd, e_buf, 0, fsz, s_dif);
        }
      }
      Opal.send(ext_enc, 'each_byte_buffer', [string, self.buffer], function (write_len) {
        let bytes_written = $platform.io_write(self.fd, self.buffer, 0, offset, write_len);
        if (bytes_written < write_len) $raise(Opal.IOError, 'could not write all data');
        offset += write_len;
        total_wsize += write_len;
      });
      return total_wsize;
    }
  end

  if `$platform.io_read`
    def read(length = nil, out_string = nil)
      # Reads bytes from the stream; the stream must be opened for reading:
      # If length is nil, reads all bytes using the stream’s data mode.
      # Otherwise reads up to length bytes in binary mode.
      # Returns a string (either a new string or the given out_string
      # buffer, which receives the bytes read) containing the bytes read.
      # The encoding of the string depends on both length and out_string.
      %x{
        let buf = nil;
        if (out_string !== nil) {
          buf = $coerce_to_or_raise(out_string, Opal.String, 'to_str');
          // (a primitive String is Opal's frozen literal: a frozen buffer is
          // refused before the stream is read from)
          if (typeof buf === 'string')
            $raise(Opal.FrozenError, 'can\'t modify frozen String: "' + buf + '"');
          Opal.deny_frozen_access(buf);
        }

        try {
          check_readable(self);
          // (a read follows the buffered IO#write bytes, as CRuby's does)
          flush_pending(self);
          let xenc, binm;
          if (length !== nil && length !== Infinity) {
            if (!length['$is_a?'](Opal.Integer))
              length = $coerce_to_or_raise(length, Opal.Integer, 'to_int');
            // (CRuby's rb_io_read checks the length against the signed long
            // range: bignum_value probes answer RangeError; Infinity, the
            // internal no-limit sentinel, stays exempt)
            if (Number.isFinite(length) && (length >= Math.pow(2, 63) || length < -Math.pow(2, 63)))
              $raise(Opal.RangeError, "bignum too big to convert into 'long'");
            if (length < 0) $raise(Opal.ArgumentError, 'negative length ' + length + ' given');
            xenc = #{::Encoding::BINARY};
            binm = true;
            if (self.$eof()) {
              // (at end-of-stream CRuby still clears the buffer; it answers
              // nil for a length-bound read, "" for the zero-length form)
              if (buf !== nil) {
                Opal.set_string_data(buf, '');
                return length === 0 ? buf : nil;
              }
              return length === 0 ? $str('', xenc) : nil;
            }
          } else {
            xenc = !is_nil(self.ext_enc) ? self.ext_enc : #{::Encoding.default_external};
            if (self.$eof()) {
              if (buf !== nil) {
                Opal.set_string_data(buf, '');
                Opal.set_encoding(buf, xenc.$name());
                return buf;
              }
              return $str('', xenc);
            }
            binm = self.binmode;
            length = Infinity;
          }

          // the true length limit will be the smaller of:
          // - max JS String size, which is Number.MAX_SAFE_INTEGER
          // - max ArrayBuffer size, which is implementation dependent
          // Pending ungetc/ungetbyte bytes answer first; a length-bound read
          // consumes at most that many of them, the file region follows.
          let un = unget_drain(self, length),
            read_end = self.pos + (length - un),
            read_len = self.buffer.$size(),
            bytes_read = 0,
            total_bytes_read = un;
          while (self.pos < read_end) {
            if ((self.pos + read_len) > read_end) read_len = read_end - self.pos;
            let s = self.buffer.$size();
            if (s < (total_bytes_read + read_len)) self.buffer.$resize(s + read_len);
            bytes_read = $platform.io_read(self.fd, self.buffer, total_bytes_read, self.pos, read_len, self.file);
            total_bytes_read += bytes_read;
            self.pos += bytes_read;
            if (bytes_read < read_len) break;
          }
          // a full read of length > 0 that got nothing is at EOF: CRuby
          // answers nil (the empty string is only the length-0 answer);
          // files and emulated pipes took the eof guard above, so this
          // branch is the real OS pipes and the ttys; pending ungets count
          // as having gotten something
          if (length !== nil && length !== Infinity && total_bytes_read === 0) {
            if (buf !== nil) { Opal.set_string_data(buf, ''); return buf; }
            return length === 0 ? $str('', xenc) : nil;
          }
          let result = self.buffer.$get_raw_string(0, total_bytes_read, xenc, false);
          if (!is_nil(self.int_enc) && !truthy(binm)) result.$force_encoding(self.int_enc);
          if (buf !== nil) {
            // CRuby fills the given buffer and answers it: the length form
            // reads binary and keeps the buffer's own encoding tag, the
            // no-length form re-tags the buffer with the stream's encoding
            Opal.set_string_data(buf, result.valueOf());
            if (length === nil || length === Infinity)
              Opal.set_encoding(buf, result.$encoding().$name());
            return buf;
          }
          return result;
        } finally {
          // shrink buffer to original size, freeing memory
          if (self.buffer.$size() !== DEFAULT_BUFFER_SIZE) self.buffer.$resize(DEFAULT_BUFFER_SIZE);
        }
      }
    end

    def readbyte
      # Reads and returns the next byte (in range 0..255) from the stream;
      # raises EOFError if already at end-of-stream.
      %x{
        check_readable(self);
        let b = self.$getbyte();
        if (self.$eof()) $raise(Opal.EOFError, 'end of file reached');
        return b;
      }
    end

    def readchar
      # Reads and returns the next 1-character string from the stream; raises EOFError if already at end-of-stream.
      %x{
        check_readable(self);
        let c = self.$getc();
        // (CRuby's readchar raises EOFError only when nothing was read;
        // reaching eof *after* the last character must still return it)
        if (c == null || c === nil) $raise(Opal.EOFError);
        if (truthy(self.binmode)) return $str(c, #{::Encoding::BINARY});
        if (!is_nil(self.int_enc)) return $str(c, self.int_enc);
        if (!is_nil(self.ext_enc)) return $str(c, self.ext_enc);
        return c;
      }
    end

    def readline(sep = $/, limit = nil, opts = :io_line_omitted_opts, chomp: false)
      # Reads a line as with IO#gets, but raises EOFError if already at end-of-stream.
      %x{
        if (opts !== 'io_line_omitted_opts') {
          if (!opts.$$is_hash)
            $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 0..2)');
          if (opts['$key?']('chomp')) chomp = $hash_get(opts, 'chomp');
        }
        if (limit.$$is_hash) {
          if (limit['$key?']('chomp')) chomp = $hash_get(limit, 'chomp');
          limit = nil;
        }
        if (self.$eof()) $raise(Opal.EOFError, 'end of file reached');
        return self.$gets(sep, limit, $hash_new('chomp', chomp));
      }
    end

    def readlines(sep = $/, limit = nil, opts = :io_line_omitted_opts, chomp: false)
      # Reads and returns all remaining line from the stream; does not modify $_.
      %x{
        if (opts !== 'io_line_omitted_opts') {
          if (!opts.$$is_hash)
            $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 0..2)');
          if (opts['$key?']('chomp')) chomp = $hash_get(opts, 'chomp');
        }
        if (limit.$$is_hash) {
          if (limit['$key?']('chomp')) chomp = $hash_get(limit, 'chomp');
          limit = nil;
        }
        check_readable(self);

        let global_last_line = $gvars['_'];
        let res = self.$each(sep, limit, $hash_new('chomp', chomp)).$to_a();
        if (!sep['$==']($gvars['/'])) $gvars['_'] = global_last_line;
        return res;
      }
    end

    def readpartial(length, out_string = nil)
      # Reads up to length bytes from the stream; returns a string (either a new string or the given out_string).
      `return do_sysread(self, length, out_string, true, false, true)`
    end

    # @private CRuby's check for the exception: keyword of the *_nonblock methods
    def _check_exception_kwarg(exception) # @private
      unless exception == true || exception == false
        ::Kernel.raise ::ArgumentError, "expected true or false as exception: #{exception.inspect}"
      end
    end

    def read_nonblock(length, out_string = nil, exception: true)
      # Reads up to length bytes without blocking. The node platform reads its
      # fds synchronously, so a pipe with no data answers Errno::EAGAIN rather
      # than blocking, matching CRuby's nonblocking read(2).
      _check_exception_kwarg(exception)
      @nonblock = true # (CRuby's read_nonblock sets O_NONBLOCK on the fd; the
                       # marker is read by io/nonblock's nonblock?)
      `return do_sysread(self, length, out_string, true, true, exception !== false)`
    end

    def write_nonblock(string, _opts = nil, exception: true)
      # Writes the string without blocking; see read_nonblock for the
      # platform note.
      _check_exception_kwarg(exception)
      if _opts
        raise NotImplementedError, 'out_string buffer is currently not supported'
      end
      @nonblock = true # (as read_nonblock does: CRuby sets O_NONBLOCK on the fd)
      # write_nonblock skips the external-encoding transcode that write
      # performs: the string goes out as its own bytes via syswrite. CRuby's
      # rb_io_write_nonblock flushes the buffered IO#write content first.
      begin
        flush
        syswrite(string)
      rescue ::Errno::EAGAIN
        # (CRuby's write_nonblock converts EAGAIN to the :wait_writable
        # sentinel when exception: false; the raise itself answers the
        # IO::EAGAINWaitWritable uclass, which carries WaitWritable)
        return :wait_writable if exception == false
        raise
      rescue ::Errno::EPIPE
        %x{ purge_failed(self); }
        raise
      end
    end

    def set_encoding_by_bom
      # If the stream begins with a BOM (byte order marker),
      # consumes the BOM and sets the external encoding accordingly;
      # returns the result encoding if found, or nil otherwise
      %x{
        if (self.opened === 'write' || self.closed === 'read' || self['$closed?']()) return nil;
        if (!truthy(self.binmode)) $raise(Opal.ArgumentError, 'ASCII incompatible encoding needs binmode');
        // (CRuby refuses when the stream carries an encoding of its own;
        // conversion (external+internal) is the second guard. Opal's rb
        // open-mode stores a BINARY external where CRuby keeps only the
        // binmode flag, so the rb case slips through as it does there.)
        if (!is_nil(self.int_enc) && !is_nil(self.ext_enc) && self.ext_enc !== #{::Encoding::BINARY})
          $raise(Opal.ArgumentError, 'encoding conversion is set');
        if (!is_nil(self.ext_enc) && self.ext_enc !== #{::Encoding::BINARY}) {
          $raise(Opal.ArgumentError, 'encoding is set to ' + self.ext_enc.$to_s() + ' already');
        }

        let encoding = nil;

        // read up to 4 bytes
        let bytes_read = $platform.io_read(self.fd, self.buffer, 0, 0, 4, self.file);

        // get the read bytes
        let bom = [];
        Opal.send(self.buffer, 'each_byte', [0, bytes_read], function (byte) {
          bom.push(byte);
        });

        function bom_eq(b) {
          if (bom.length !== b.length) return false;
          for (let i = 0; i < b.length; i++) if (bom[i] !== b[i]) return false;
          return true;
        }

        if (bom.length === 4) {
          // check for 4 byte BOMS
          if (bom_eq([0x00, 0x00, 0xFE, 0xFF])) encoding = #{::Encoding::UTF_32BE};
          else if (bom_eq([0xFF, 0xFE, 0x00, 0x00])) encoding = #{::Encoding::UTF_32LE};
          else if (bom_eq([0xDD, 0x73, 0x66, 0x73])) encoding = false; // UTF-EBCDIC
          else if (bom_eq([0x84, 0x31, 0x95, 0x33])) encoding = false; // GB18030
          if (is_nil(encoding)) bom.pop(); // 4 -> 3
        }

        if (bom.length === 3) {
          // check for 3 byte BOMS
          if (bom_eq([0xEF, 0xBB, 0xBF])) encoding = #{::Encoding::UTF_8};
          else if (bom_eq([0x2B, 0x2F, 0x76])) encoding = false; // UTF-7
          else if (bom_eq([0xF7, 0x64, 0x4C])) encoding = false; // UTF-1
          else if (bom_eq([0x0E, 0xFE, 0xFF])) encoding = false; // SCSU
          else if (bom_eq([0xFB, 0xEE, 0x28])) encoding = false; // BOCU-1
          if (is_nil(encoding)) bom.pop(); // 3 -> 2
        }

        if (bom.length === 2) {
          // check for 2 byte BOMS
          if (bom_eq([0xFE, 0xFF])) encoding = #{::Encoding::UTF_16BE};
          else if (bom_eq([0xFF, 0xFE])) encoding = #{::Encoding::UTF_16LE};
        }

        if (truthy(encoding)) {
          self.pos = bom.length;
          self.ext_enc = encoding;
          return encoding;
        }

        return nil;
      }
    end

    def sysread(length, out_string = nil)
      # Behaves like IO#readpartial, except that it uses low-level system functions.
      `return do_sysread(self, length, out_string, false, false, true)`
    end
  else
    alias read __not_implemented__
    alias readbyte __not_implemented__
    alias readchar __not_implemented__
    alias readline __not_implemented__
    alias readlines __not_implemented__
    alias set_encoding_by_bom __not_implemented__
    alias sysread __not_implemented__
  end

  if `$platform.io_open_path`
    def reopen(path_or_io, mode = nil, opts = :io_reopen_omitted_opts, **enc_opts)
      # Reassociates the stream with another stream, which may be of a different class.
      # This method may be used to redirect an existing stream to a new destination.
      %x{
        if (opts !== 'io_reopen_omitted_opts' && !opts.$$is_hash)
          $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 1..2)');
        let other_io = null, path = null;
        // (CRuby's rb_io_reopen: an IO argument is used as it stands - #to_io
        // is never sent - anything else goes through IO.try_convert first,
        // then the path conversion)
        if (path_or_io['$is_a?'](Opal.IO)) {
          other_io = path_or_io;
        } else if (truthy(path_or_io)) {
          // (IO.try_convert shape: to_io is only sent when it exists)
          let conv = path_or_io['$respond_to?']('to_io')
            ? $send(path_or_io, 'to_io', [], null) : nil;
          if (conv != null && conv !== nil && !conv['$is_a?'](Opal.IO))
            $raise(Opal.TypeError, "can't convert into IO");
          if (conv != null && conv !== nil) other_io = conv;
          else path = $coerce_to_or_raise(path_or_io, Opal.String, "to_path");
        }

        if (self.fd && (self.opened === 'duplex' || self.opened === 'write') && self.closed !== 'write' && !self['$closed?']()) {
          self.$fsync();
        }

        if (path !== null) {
          // (CRuby's reopen(path) re-opens with the stream's current access
          // flags when no mode is given - a write-only stream stays writable,
          // 'w' keeps its O_TRUNC, an appending stream keeps O_APPEND.)
          if (truthy(mode)) {
            mode = mode.split(':')[0];
            let mf = Opal.mode_to_flags(mode);
            if (mf === nil) $raise(Opal.ArgumentError, 'invalid access mode ' + mode);
            mode = mf;
          } else {
            const o = Opal.File.Constants;
            mode = (self.flags | 0) & (o.CREAT | o.TRUNC | o.EXCL | o.RDWR | o.APPEND | o.RDONLY | o.WRONLY);
          }
          if (self.fd && !self['$closed?']()) $platform.io_close(self.fd);
          try {
            self.fd = $platform.io_open_path(path.toString(), mode);
          } catch (e) {
            if (e.$$class !== #{::Errno::ENOENT}) throw e;
            $pop_exception(e);
            if (!(self.opened === 'write' || self.opened === 'duplex')) throw e;
            self.fd = $platform.io_open_path(path.toString(), mode | Opal.File.Constants.CREAT);
          }
          self.path = path;
          self.pos = 0;
          self.flags = mode;
          // (the opened/closed split follows the NEW flags, as initialize derives it)
          const fc2 = Opal.File.Constants;
          if ((mode & fc2.RDWR) === fc2.RDWR) {
            self.opened = 'duplex';
          } else if ((mode & fc2.WRONLY) === fc2.WRONLY || (mode & fc2.APPEND) === fc2.APPEND) {
            self.opened = 'write';
          } else {
            self.opened = 'read';
          }
          self.closed = false;
          {
            let r = $to_ary($platform.io_open(self.fd, mode));
            self.tty = r[0] ?? nil;
            self.pipe = r[1] ?? nil;
            self.file = r[2] ?? nil;
          }
        } else if (!is_nil(other_io)) {
          if (self['$closed?']()) $raise(Opal.IOError, 'closed stream');
          if (other_io['$closed?']()) $raise(Opal.IOError, 'other closed stream');
          if ((other_io.opened === 'duplex' || other_io.opened === 'write') && other_io.closed !== 'write') {
            other_io.$fsync();
          }
          // (CRuby's reopen(io) dup2's the target's descriptor: the path is
          // taken from the target but never reopened *through the target's
          // path string* - <STDOUT> included - and the target keeps its own
          // descriptor. mspec's output_to_fd matcher restores $stdout with
          // reopen(dup) and then closes the dup: sharing the number here
          // would close the real stdio fd.)
          self.path = other_io.$path();
          let new_fd = dup_fd_of(other_io);
          if (self.fd && !self['$closed?']() && new_fd !== self.fd) $platform.io_close(self.fd);
          self.fd = new_fd;
          self['$pos='](other_io.pos);
          self.opened = other_io.opened;
          self.binmode = other_io.binmode;
          // (CRuby re-binds the stream to the other IO's class: reopen(File)
          // turns an IO into a File, reopen(IO) turns a File into an IO)
          self.$$class = other_io.$$class;
          {
            let r = $to_ary($platform.io_open(self.fd, other_io.flags));
            self.tty = r[0] ?? nil;
            self.pipe = r[1] ?? nil;
            self.file = r[2] ?? nil;
          }
        } else if (truthy(self.path)) {
          if (self.fd && !self['$closed?']()) $platform.io_close(self.fd);
          try {
            self.fd = $platform.io_open_path(path.toString(), self.flags);
          } catch (e) {
            if (e.$$class !== #{::Errno::ENOENT}) throw e;
            $pop_exception(e);
            self.fd = $platform.io_open_path(path.toString(), Opal.mode_to_flags('w+'));
          }
        }

        if (self.opened === 'duplex') {
          self.closed = false;
        } else if (self.opened === 'read') {
          self.closed = 'write';
        } else if (self.opened === 'write') {
          self.closed = 'read';
        }

        if (truthy(self.binmode)) self.binmode = self.$binmode();
        self.close_on_exec = self.fd > 2;

        return self;
      }
    end
  else
    alias reopen __not_implemented__
  end

  def rewind
    # Repositions the stream to its beginning, setting both the position and the line number to zero.
    `check_open(self)`
    # (the pending IO#write bytes go out before the rewind, as CRuby's do)
    `flush_pending(self)`
    @lineno = 0
    @pos = 0
    @unget = nil    # (rewind drops the pending ungetc bytes, as in CRuby)
    @buffered = nil
    0               # (CRuby's rewind answers 0)
  end

  def seek(offset, whence = SEEK_SET)
    # Seeks to the position given by integer offset (see Position) and constant whence.
    %x{
      check_open(self);
      do_sysseek(self, offset, whence);
    }
    0
  end

  def set_encoding(ext_enc, int_enc = nil, opts = :io_se_omitted_opts, **enc_opts)
    %x{
      // (CRuby's rb_io_set_encoding is argc-aware: one or two arguments, the
      // second doubling as the options Hash; a third positional is an arity
      // error. Opal delivers the keyword arguments in **enc_opts, so the
      // positional options-Hash form stays unreachable, but the non-Hash
      // third argument is refused.)
      if (opts !== 'io_se_omitted_opts')
        $raise(Opal.ArgumentError, 'wrong number of arguments (given 3, expected 1..2)');

      let nl_opt = $hash_get(enc_opts, 'newline'),
        nl_given = enc_opts['$key?']('newline'),
        bmode_opt = truthy($hash_get(enc_opts, 'binmode'));

      if (nl_given && !(nl_opt === 'crlf' || nl_opt === 'cr' || nl_opt === 'lf' ||
                        nl_opt === 'universal')) {
        // (CRuby names the offending Symbol in the message and stays silent
        // for other values; Symbol == String in Opal, so the suffix always
        // reads - mspec's matcher matches by inclusion either way)
        let nl_label = (nl_opt === nil || !nl_opt.$$is_string) ? '' : ': ' + nl_opt;
        $raise(Opal.ArgumentError, 'unexpected value for newline option' + nl_label);
      }
      if ((bmode_opt || truthy(self.binmode)) &&
          (nl_given || truthy($hash_get(enc_opts, 'universal_newline')) ||
           truthy($hash_get(enc_opts, 'crlf_newline')) || truthy($hash_get(enc_opts, 'cr_newline')) ||
           truthy($hash_get(enc_opts, 'ascii_newline'))))
        $raise(Opal.ArgumentError, 'newline decorator with binary mode');

      let is_stdio = self.fd && self.fd < 3,
        enc_def_int = #{::Encoding.default_internal},
        ext_def = #{::Encoding.default_external},
        BINARY = #{::Encoding::BINARY},
        ext_arg = !is_nil(ext_enc),
        int_told = !is_nil(int_enc),
        new_ext = ext_arg ? (ext_enc['$is_a?'](Opal.Encoding) ? ext_enc : undefined) : nil,
        // (JS null until the ':' inside an external name fills it; then the
        // internal part as a String, or Opal nil for the empty part)
        colon_int = null;

      if (ext_arg && new_ext === undefined) {
        ext_enc = $coerce_to_or_raise(ext_enc, Opal.String, "to_str");
        // (Onigmo reads encoding names as bytes: a name in a non-ASCII-
        // compatible encoding is refused before the lookup; a UTF-8 name
        // with non-ASCII letters falls through to the unknown-name error)
        if (!ext_enc.$encoding()['$ascii_compatible?']())
          $raise(Opal.ArgumentError, 'invalid encoding name (non ASCII)');
        if (!int_told) {
          let parts = ext_enc.split(':');
          ext_enc = parts[0];
          if (parts.length > 1)
            colon_int = parts[1] === '' ? nil : parts[1];
        } else if (ext_enc.$$is_string && ext_enc.includes(':')) {
          // (CRuby splits the name even when an internal argument is given)
          let parts = ext_enc.split(':');
          ext_enc = parts[0];
          colon_int = parts[1] === '' ? nil : parts[1];
        }
        // A '-' names no encoding: leave the external one as it stands.
        new_ext = String(ext_enc) === '-' ? nil : Opal.Encoding.$find(ext_enc);
      }

      if (int_told) {
        if (!ext_arg) {
          // (CRuby reaches for the external encoding name before noticing
          // there is none to attach: nil converts with a TypeError)
          $raise(Opal.TypeError, 'no implicit conversion of nil into String');
        } else if (!int_enc['$is_a?'](Opal.Encoding) && int_enc !== nil) {
          int_enc = $coerce_to_or_raise(int_enc, Opal.String, "to_str");
          if (!int_enc.$encoding()['$ascii_compatible?']())
            $raise(Opal.ArgumentError, 'invalid encoding name (non ASCII)');
          // The '-' of a "r:UTF-8:-" style mode means no transcoding.
          int_enc = String(int_enc) === '-' ? nil : Opal.Encoding.$find(int_enc);
        }
      } else if (colon_int !== null) {
        // (the ':' form names the internal too; '-' means no transcoding)
        if (colon_int === '-') {
          int_enc = nil;
        } else if (colon_int !== nil) {
          int_enc = Opal.Encoding.$find(colon_int);
        }
      }

      // (the ASCII-compatibility gate of rb_io_set_encoding, probed on
      // CRuby 4.0.9: a readable text stream refuses an ASCII-incompatible
      // external - the named one, or the default_external for the nil form -
      // unless the internal actually in play (named by argument or ':', else
      // default_internal) is ASCII-compatible; write-only streams are exempt)
      let resolved_int = is_nil(int_enc) ? nil : int_enc;
      if (is_nil(resolved_int) && !ext_arg && colon_int === null && !is_stdio)
        resolved_int = enc_def_int;
      let gate_ext = is_nil(new_ext) ? (ext_arg ? nil : ext_def) : new_ext;
      if (!is_nil(gate_ext) && gate_ext['$ascii_compatible?']() === false &&
          self.opened !== 'write' && !(truthy(self.binmode) || bmode_opt) &&
          (is_nil(resolved_int) || resolved_int['$ascii_compatible?']() === true))
        $raise(Opal.ArgumentError, 'ASCII incompatible encoding needs binmode');

      if (!ext_arg) {
        // (CRuby pins the external default at the set_encoding moment when
        // default_internal is set - a binmode stream included; a BINARY
        // default_external stays late-bound, the stream follows later
        // default changes. The internal pins to default_internal, and a
        // BINARY external never transcodes whatever the defaults say.)
        if (is_stdio || is_nil(ext_def) || ext_def === BINARY || is_nil(enc_def_int))
          self.ext_enc = nil;
        else
          self.ext_enc = ext_def;
        if (is_stdio)
          self.int_enc = nil;
        else if (!is_nil(self.ext_enc) && self.ext_enc === BINARY)
          self.int_enc = nil;
        else if (is_nil(self.ext_enc) && ext_def === BINARY)
          self.int_enc = nil;
        else
          self.int_enc = enc_def_int;
        return self;
      }

      self.ext_enc = new_ext;
      // (the internal only falls back to default_internal when it was never
      // named at all - a '-' second argument decides on nil, binmode does not)
      if (is_nil(int_enc) && !int_told && colon_int === null && !is_stdio)
        int_enc = enc_def_int;
      self.int_enc = int_enc === self.ext_enc ? nil : int_enc;
      // (a BINARY external encoding turns the transcoding off entirely)
      if (!is_nil(self.ext_enc) && self.ext_enc === BINARY)
        self.int_enc = nil;
      return self;
    }
  end

  if `$platform.io_fstat`
    def stat
      # Returns status information for ios as an object of type File::Stat.
      `check_open(self)`
      ::File::Stat.new(@path, `$platform.io_fstat(self.fd)`)
    end
  else
    alias stat __not_implemented__
  end

  def sync
    # Returns the current sync mode of the stream. When sync mode is true,
    # all output is immediately flushed to the underlying operating system
    # and is not buffered by Ruby internally.
    `check_open(self)`
    @sync
  end

  def sync=(bool)
    # Sets the sync mode for the stream to the given value; returns the given value.
    `check_open(self)`
    @sync = !!bool
    # (CRuby's rb_io_sync_write flushes the pending buffer when sync is set)
    %x{
      try {
        flush_pending(self);
      } catch (e) {
        self.write_pending = nil; // (io_purge_failed)
        throw e;
      }
    }
  end

  def fsync
    # Immediately writes to disk all data buffered in the stream, via the operating system’s fsync(2).
    # Raises an exception if the operating system does not support fsync(2).
    %x{
      check_open(self);
      // (the syswrite sync tail calls fsync for the fd sync only; the
      // buffer was just written by that very call)
      if (!self.in_fsync) {
        self.in_fsync = true;
        try { self.$flush(); } finally { self.in_fsync = false; }
      }
      $platform.io_fsync(self.fd);
    }
    0
  end

  def sysseek(offset, whence = ::IO::SEEK_SET)
    # Behaves like IO#seek, except that it:
    # Uses low-level system functions.
    # Returns the new position.
    %x{
      check_open(self);
      check_buffered(self, 'sysseek');
      return do_sysseek(self, offset, whence);
    }
  end

  def syswrite(object)
    # Writes the given object to self, which must be opened for writing (see Modes);
    # returns the number bytes written. If object is not a string is converted via method to_s.
    %x{
      check_writable(self);
      // (CRuby warns when syswrite jumps the buffered IO#write content; a
      // failed direct write also discards that buffer, io_buffer_clear)
      let pend = self.write_pending;
      if (self.buffered_w === true && pend !== undefined && pend !== nil &&
          pend !== null && pend.length &&
          truthy(self.file) && !truthy(self.pipe) && !truthy(self.sync)) {
        self.buffered_w = nil;
        $gvars['stderr'].$puts('warning: syswrite for buffered IO');
      }
      let string = $coerce_to_or_raise(object, Opal.String, "to_s");
      let total_wsize = 0, wrote_all = true;
      try {
        Opal.send(string.$binary_encoding(), 'each_byte_buffer', [string, self.buffer], function (write_len) {
          if (!wrote_all) return; // (the walk keeps calling after the short write)
          let bytes_written = $platform.io_write(self.fd, self.buffer, 0, self.pos, write_len);
          // (CRuby's rb_io_write on a nonblocking fd: what made it through a
          // short write(2) is the answer; EAGAIN only surfaces when nothing
          // got through at all, and a non-pipe short write is plain impossible)
          if (bytes_written < write_len) {
            wrote_all = false;
            if (total_wsize > 0) return;
            if (truthy(self.pipe)) $raise(#{::IO::EAGAINWaitWritable});
            $raise(Opal.IOError, 'could not write all data');
          }
          self.pos += bytes_written;
          total_wsize += bytes_written;
        });
      } catch (e) {
        // (io_buffer_clear: a failed write drops the pending IO#write bytes)
        purge_failed(self);
        throw e;
      }
      if (total_wsize > 0) {
        // (delivered content: the pipe's buffered state goes live from here)
        let pp = $platform.pipes && $platform.pipes[self.fd];
        if (pp) pp.had_data = true;
      }
      if (!wrote_all) return total_wsize;
      if (self.sync && $platform.io_fsync) self.$fsync();
      return total_wsize;
    }
  end

  alias tell pos

  # Get the internal timeout duration or nil if it was not set.
  #   or
  # Sets the internal timeout to the specified duration or nil.
  # The timeout applies to all blocking operations where possible.
  attr_accessor :timeout

  alias to_i fileno

  def to_io
    self
  end

  alias to_path path

  alias tty? isatty

  # Pushes back (“unshifts”) the given data onto the stream’s buffer,
  # placing the data so that it is next to be read; returns nil
  def ungetbyte(code)
    %x{
      check_open(self);
      if (self.opened === 'write' || self.closed === 'read' || self.closed === 'both')
        #{raise IOError, 'not opened for reading'};
      if (is_nil(code)) return nil;
      let bytes;
      if (code.$$is_number) {
        // (CRuby masks the byte, it never raises RangeError)
        bytes = [((code % 256) + 256) % 256];
      } else {
        // (tag aware, as in ungetc)
        bytes = $coerce_to_or_raise(code, Opal.String, 'to_str').$bytes();
      }
      unget_push(self, bytes);
      return nil;
    }
  end

  # Pushes back (“unshifts”) the given data onto the stream’s buffer,
  # placing the data so that it is next to be read; returns nil
  def ungetc(code)
    %x{
      check_open(self);
      if (self.opened === 'write' || self.closed === 'read' || self.closed === 'both')
        #{raise IOError, 'not opened for reading'};
      if (is_nil(code)) $raise(Opal.TypeError, 'no implicit conversion of nil into String');
      let bytes;
      if (code.$$is_number) {
        // (an Integer is a codepoint in the stream's external encoding)
        let enc = self.ext_enc;
        if (!is_nil(enc) && enc !== #{::Encoding::UTF_8} && code >= 0 && code < 256) {
          bytes = [code];
        } else {
          bytes = Array.from(new TextEncoder().encode(String.fromCodePoint(code)));
        }
      } else {
        code = $coerce_to_or_raise(code, Opal.String, 'to_str');
        // (String#bytes is tag aware: it hands back the string's own bytes -
        // UTF-8 for a decoded string, raw bytes for a BINARY-tagged one)
        bytes = code.$bytes();
      }
      unget_push(self, bytes);
      return nil;
    }
  end

  def write(*objects)
    # Writes each of the given objects to self, which must be opened for writing (see Access Modes);
    # returns the total number bytes written; each of objects that is not a string is converted via method to_s.
    %x{
      // (CRuby's single-argument IO#write skips the mode check entirely: an
      // empty write answers 0 even on a read-only or closed stream, and the
      // writability error of a real write surfaces from the write itself.
      // With two or more arguments io.c's GetWriteIO runs the mode check up
      // front, so even an all-empty multi write raises.)
      if (objects.length > 1) check_writable(self);
      let total_wsize = 0;
      // (CRuby validates or transcodes against the external encoding before
      // the bytes go to the encoder; Opal's retag-then-encode model needs
      // the two guards io.c performs for the ASCII-compatible encodings)
      function check_write_encoding(io, str) {
        let ext = io.ext_enc;
        if (is_nil(ext) || truthy(io.binmode)) return;
        let src = str.$encoding();
        let ext_name = ext.$name();
        if (src === #{::Encoding::UTF_8} && ext !== #{::Encoding::UTF_8} &&
            !/^UTF-(16|32)/.test(ext_name)) {
          // (invalid bytes in a UTF-8 tagged String: io.c's
          // rb_str_encode pair check reports them before conversion)
          let bytes = str['$bytes']();
          let i = 0, bad = null, end = 0;
          while (i < bytes.length) {
            let b = bytes[i];
            if (b <= 0x7f) { i++; continue; }
            let len = b >= 0xf0 ? 4 : b >= 0xe0 ? 3 : b >= 0xc0 ? 2 : 1;
            if (b < 0xc2 || b > 0xf4) { bad = i; end = i + 1; break; }
            let run = 1;
            while (run < len && i + run < bytes.length && (bytes[i + run] & 0xc0) === 0x80) run++;
            if (run !== len) { bad = i; end = i + run; break; }
            i += len;
          }
          if (bad !== null) {
            let hex = '';
            for (let k = bad; k < end; k++)
              hex += '"' + bytes[k].toString(16).padStart(2, '0') + '"';
            $raise(#{::Encoding::InvalidByteSequenceError}, hex + ' on UTF-8');
          }
        } else if (src === #{::Encoding::BINARY} && ext !== #{::Encoding::BINARY} &&
                   !(ext.$$name && ext.$$name.indexOf('ASCII') !== -1)) {
          // (a non-ASCII BINARY String only survives into an
          // ASCII-compatible external; CRuby fails it at the ASCII-8BIT
          // to UTF-8 step of the conversion chain)
          let bytes = str['$bytes']();
          for (let i = 0; i < bytes.length; i++) {
            if (bytes[i] >= 0x80) {
              $raise(#{::Encoding::UndefinedConversionError},
                '"' + bytes[i].toString(16).padStart(2, '0') + '" from ASCII-8BIT to UTF-8');
            }
          }
        }
      }
      for (const obj of objects) {
        if (is_nil(obj)) continue;
        let str = $coerce_to_or_raise(obj, Opal.String, "to_s");
        check_write_encoding(self, str);
        // syswrite will use the str binary_encoding, encode accordingly
        if (!is_nil(self.ext_enc) && self.ext_enc !== #{::Encoding::BINARY}) str = $str(str, self.ext_enc);
        // (text-mode newline translation on the write side; binmode
        // switches it off, :universal and :lf write newlines as they are;
        // the JS-level replace keeps the string's own encoding tag, which
        // String#gsub would drop)
        if ((self.write_nl === 'crlf' || self.write_nl === 'cr') && !truthy(self.binmode)) {
          let target = String(str.$$is_string ? str.valueOf() : str);
          if (target.indexOf('\n') !== -1) {
            target = target.replace(/\n/g, self.write_nl === 'crlf' ? '\r\n' : '\r');
            str = $str(target, str.$binary_encoding() || #{::Encoding::UTF_8});
          }
        }
        if (str === '') continue;
        // (the single-argument path reaches the mode check only here, when
        // there are real bytes to write; the multi-argument check above is
        // idempotent against this one)
        check_writable(self);
        // (CRuby's userspace write buffer: the bytes wait on it until a
        // sync stream flushes, an explicit flush, or close runs them; the
        // fd's errors - the closed-pipe EPIPE - surface there, not here)
        if (self.write_pending === undefined || self.write_pending === nil || self.write_pending === null)
          self.write_pending = [];
        self.write_pending.push(str);
        self.buffered_w = true; // (the syswrite warning guard reads this)
        // (CRuby's stdio buffer has a capacity and empties when it fills,
        // so a long unflushed IO#write still reaches the fd in blocks - a
        // child process piping to a closed reader dies instead of buffering
        // forever). The 64K figure is the OS pipe capacity the emulated
        // Pipe mirrors; flushing a full buffer that cannot be delivered
        // raises right here, as CRuby's mid-write fflush failure does.
        if (self.pending_bytes === undefined) self.pending_bytes = 0;
        self.pending_bytes += str.$bytesize();
        if (self.pending_bytes >= 65536) {
          try {
            flush_pending(self);
          } catch (e) {
            self.pending_bytes = 0; // (the dive cleared the queue)
            throw e;
          }
          self.pending_bytes = 0;
        }
          // (bytes queued while the pipe still stands are live buffered
        // content: losing the other end then makes flush/close raise)
        if (truthy(self.pipe) && !$platform.pipe_end_closed(self.fd))
          self.pending_queued_healthy = true;
        total_wsize += str.$bytesize();
        if (truthy(self.sync)) {
          try {
            flush_pending(self);
          } catch (e) {
            // (io_purge_failed: the failed sync write discards the buffer)
            self.write_pending = nil;
            self.pending_bytes = 0;
            throw e;
          }
        }
      }
      return total_wsize;
    }
  end
end

require 'corelib/file/constants'

# ($stdin/$stdout/$stderr's assignment guards are accessors in corelib/variables.rb,
# which boots before this file's ::STDIN/::STDOUT/::STDERR writes below.)
# (CRuby's predefined streams wrap the descriptors without a mode check -
# rb_get_stdstdio never consults F_GETFL for an explicit mode. Mode-less
# IO.new takes the descriptor's real access mode, which is also what lets
# a spawn :err => :close child boot at all: its fd 2 refuses writes, and
# an explicit 'w' would abort boot with EINVAL, as it does in CRuby.)
::STDIN = $stdin = ::IO.new(0, path: '<STDIN>').set_encoding(nil, nil)
::STDOUT = $stdout = ::IO.new(1, path: '<STDOUT>').set_encoding(nil, nil)
::STDERR = $stderr = ::IO.new(2, path: '<STDERR>').set_encoding(nil, nil)

# The default output of print/puts without an explicit IO, and of IO.copy_stream.
$> = $stdout
