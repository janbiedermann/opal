# helpers: raise, send, yieldX, yield1, pop_exception, str
# backtick_javascript: true

require 'corelib/string/encoding'

class ::IO
  # The helpers below are spliced at the IO body level: a class-body
  # x-string reaches only that class’s own x-strings (AGENTS), and Storage
  # and Slice method bodies need these too. Constants inside the function
  # bodies are qualified, since they are looked up when the functions run.
    %x{
      let size_map = new Map()
      .set('U8', 1).set('S8', 1)
      .set('u16', 2).set('U16', 2).set('s16', 2).set('S16', 2)
      .set('u32', 4).set('U32', 4).set('s32', 4).set('S32', 4)
      .set('u64', 8).set('U64', 8).set('s64', 8).set('S64', 8)
      .set('f16', 2).set('F16', 2)
      .set('f32', 4).set('F32', 4)
      .set('f64', 8).set('F64', 8);

      let fun_map = new Map()
      .set('U8', 'Uint8').set('S8', 'Int8')
      .set('u16', 'Uint16').set('U16', 'Uint16').set('s16', 'Int16').set('S16', 'Int16')
      .set('u32', 'Uint32').set('U32', 'Uint32').set('s32', 'Int32').set('S32', 'Int32')
      .set('u64', 'BigUint64').set('U64', 'BigUint64').set('s64', 'BigInt64').set('S64', 'BigInt64')
      .set('f16', 'Float16').set('F16', 'Float16')
      .set('f32', 'Float32').set('F32', 'Float32')
      .set('f64', 'Float64').set('F64', 'Float64');

      function is_le(buffer_type_s) {
        let c = buffer_type_s[0];
        return (c === 'u' || c === 's' || c === 'f') ? true : false;
      }

      // Ruby 4.1 split the class: IO::Buffer::Storage owns its memory, a
      // Slice views one. A view stores an offset into its immediate source
      // and resolves that chain on every access (CRuby's io_buffer.c does
      // the same, and its views hold offsets rather than pointers). So a
      // storage's resize, free, transfer or re-initialization invalidates
      // exactly the views whose range no longer fits, and shrinking a view
      // back into range makes it valid again.
      //
      // Field shape:
      //   flags      the public flag bits, as CRuby's view flags: a Slice has
      //              none (CRuby keeps only its private SLICE bit);
      //   src        nil for an ordinary Storage, the String for a ::for one,
      //              the viewed Buffer for a Slice;
      //   $$data_view the memory a Storage holds: its own allocation, or the
      //              String's bytes copied for a ::for one (Opal has no zero
      //              copy); null once freed or transferred. A Slice has none,
      //              it resolves its window through src;
      //   vbase      the view's offset within its source (or within the String
      //              copy for a ::for Storage);
      //   vsize      the logical size, the answer of #size even when invalid;
      //   root       the Storage whose lock_count counts the locks;
      //   lock_count only used on a Storage.
      //
      // The plain `data_view` property answers the *resolved* window, which
      // is what the corelib decoders, IO and StringIO read off a buffer; for
      // a Storage that is its allocation, for a Slice the window it views.

      // CRuby's io_buffer_try_get_bytes: resolve the source chain to a
      // range of live memory. {dv, off, size} answers success (dv null for
      // a storage that references no memory), null answers failure - the
      // invalidated state.
      function try_get_bytes(buf) {
        let length = buf.vsize, offset = 0, node = buf;
        for (;;) {
          let src = node.src;
          if (src === nil || src == null) {
            // A source-less Storage: its own allocation, its base always at
            // offset 0 of it (a freed one has none).
            let dv = (node.$$data_view === nil || node.$$data_view == null) ? null : node.$$data_view;
            return { dv: dv, off: offset, size: length };
          }
          let source_dv = null, source_size;
          if (src.$$is_string) {
            // The String-backed Storage: its own copy of the String's bytes.
            source_dv = (node.$$data_view === nil || node.$$data_view == null) ? null : node.$$data_view;
            source_size = source_dv === null ? 0 : source_dv.byteLength;
          } else {
            source_size = src.vsize;
          }
          let rel = node.vbase;
          if (rel > source_size || length > source_size - rel) return null;
          offset += rel;
          if (source_dv !== null) return { dv: source_dv, off: offset, size: length };
          node = src;
        }
      }

      // The resolved DataView window, or null when no memory is referenced.
      function get_dv(buf) {
        let r = try_get_bytes(buf);
        if (r === null || r.dv === null || r.size === 0) return null;
        return new DataView(r.dv.buffer, r.dv.byteOffset + r.off, r.size);
      }

      function check_valid(buf) {
        if (try_get_bytes(buf) === null) $raise(#{Buffer::InvalidatedError}, 'Buffer has been invalidated!');
      }

      function is_invalidated(buf) {
        return try_get_bytes(buf) === null;
      }

      // A freed or transferred buffer references no memory; its extent is 0
      // and reads/writes answer 0 rather than raising.
      function is_null(buf) {
        let r = try_get_bytes(buf);
        return r === null || r.dv === null;
      }

      function ext(buf) {
        return buf.vsize;
      }

      // CRuby's io_buffer_readonly_p: the flag, or a frozen source in the
      // chain - a view of a frozen Buffer is read-only too.
      function readonly_p(buf) {
        for (;;) {
          if ((buf.flags & #{Buffer::READONLY}) > 0) return true;
          let src = buf.src;
          if (src === nil || src == null) return false;
          if (src.$$frozen) return true;
          if (src.$$is_string) return false;
          buf = src;
        }
      }

      // CRuby's io_buffer_owning_p: a source-less allocation; a view or an
      // external (String-backed) buffer does not own its memory.
      function owning_p(buf) {
        return (buf.src === nil || buf.src == null) && ((buf.flags & (#{Buffer::INTERNAL} | #{Buffer::MAPPED})) > 0);
      }

      // CRuby's io_buffer_get_bytes_for_writing order: frozen at the entry,
      // then the read-only answer, then the invalidation. Its write path
      // says 'Buffer is invalid!' where the read path says 'Buffer has been
      // invalidated!'.
      function check_writable(buf) {
        if (buf.$$frozen) Opal.deny_frozen_access(buf);
        if (readonly_p(buf)) $raise(#{Buffer::AccessError}, 'Buffer is not writable!');
        check_valid(buf);
      }

      function check_readable(buf) {
        check_valid(buf);
      }

      // CRuby's io_buffer_default_length plus the bounds refusal shared by
      // the get/clear/copy/read/write family.
      function bounds_for(buf, offset, length) {
        let s = ext(buf);
        if (length === nil || length === undefined) length = s - offset;
        length = extract_length(length);
        if (offset + length > s)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        return length;
      }

      // CRuby's io_buffer_extract_offset/length messages.
      function extract_offset(value) {
        if (typeof value !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (value < 0) $raise(Opal.ArgumentError, "Offset can't be negative!");
        return value;
      }

      function extract_length(value) {
        if (typeof value !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (value < 0) $raise(Opal.ArgumentError, "Length can't be negative!");
        return value;
      }

      // The receiver must be an IO (or convert through #to_io), like
      // rb_io_get_io; StringIO has no #to_io and is refused.
      function as_io(io) {
        if (io !== nil && io !== undefined && io['$is_a?'](#{::IO})) return io;
        if (io !== nil && io !== undefined && io['$respond_to?']('to_io')) {
          let converted = io.$to_io();
          if (converted !== nil && converted !== undefined && converted['$is_a?'](#{::IO})) return converted;
        }
        let name = (io === nil || io === undefined) ? 'nil' : io.$class().$to_s().toString();
        $raise(Opal.TypeError, 'no implicit conversion of ' + name + ' into IO');
      }

      // Build a view: CRuby's slice stores an offset into its immediate
      // source and no flags of its own (the read-only answer comes from the
      // source chain, and the SLICE label from the source being set).
      function new_slice(from, offset, length) {
        let sl = #{Buffer::Slice}.$allocate();
        sl.flags = 0;
        sl.src = from;
        sl.vbase = offset;
        sl.vsize = length;
        sl.root = from.root;
        sl.lock_count = 0;
        return sl;
      }

      function buf_header(buf) {
        let r = try_get_bytes(buf);
        let nullish = r === null || r.dv === null;
        let labels = [];
        // CRuby's io_buffer_flag_label order: NULL (no memory resolves),
        // the memory-type flags, SHARED, LOCKED, PRIVATE, READONLY (the
        // source chain), SLICE (a source is set), INVALID (resolution fails).
        if (nullish) labels.push('NULL');
        if ((buf.flags & #{Buffer::EXTERNAL}) > 0) labels.push('EXTERNAL');
        if ((buf.flags & #{Buffer::INTERNAL}) > 0) labels.push('INTERNAL');
        if ((buf.flags & #{Buffer::MAPPED}) > 0) labels.push('MAPPED');
        if ((buf.flags & #{Buffer::SHARED}) > 0) labels.push('SHARED');
        if (((buf.root.lock_count) || 0) > 0) labels.push('LOCKED');
        if ((buf.flags & #{Buffer::PRIVATE}) > 0) labels.push('PRIVATE');
        if (readonly_p(buf)) labels.push('READONLY');
        if (buf.src !== nil && buf.src != null) labels.push('SLICE');
        if (r === null) labels.push('INVALID');
        let addr = nullish ? '0000000000000000' : Opal.id(buf).toString(16);
        while (addr.length < 16) addr = '0' + addr;
        return '#<' + buf.$$class.$to_s().toString() + ' 0x' + addr + '+' +
          buf.vsize + (labels.length ? ' ' + labels.join(' ') : '') + '>';
      }

      function op_not(source, target, length) {
        let s = get_dv(source), t = get_dv(target);
        for(let i = 0; i < length;) {
          if ((length - i) > 4) {
            t.setUint32(i, ~s.getUint32(i));
            i += 4;
          } else {
            t.setUint8(i, ~s.getUint8(i));
            i++;
          }
        }
      }

      function op_and(source, target, length, mask) {
        let s = get_dv(source), t = get_dv(target), k = get_dv(mask);
        let mask_length = k.byteLength, m = 0;
        for(let i = 0; i < length; i++) {
          t.setUint8(i, s.getUint8(i) & k.getUint8(m));
          m++;
          if (m >= mask_length) m = 0;
        }
      }

      function op_or(source, target, length, mask) {
        let s = get_dv(source), t = get_dv(target), k = get_dv(mask);
        let mask_length = k.byteLength, m = 0;
        for(let i = 0; i < length; i++) {
          t.setUint8(i, s.getUint8(i) | k.getUint8(m));
          m++;
          if (m >= mask_length) m = 0;
        }
      }

      function op_xor(source, target, length, mask) {
        let s = get_dv(source), t = get_dv(target), k = get_dv(mask);
        let mask_length = k.byteLength, m = 0;
        for(let i = 0; i < length; i++) {
          t.setUint8(i, s.getUint8(i) ^ k.getUint8(m));
          m++;
          if (m >= mask_length) m = 0;
        }
      }

      // Byte copy between two DataViews; both windows are respected, the
      // source offset is relative to the source view.
      function copy_dv(source_dv, target_dv, source_offset, offset, length) {
        let source = new Uint8Array(source_dv.buffer, source_dv.byteOffset + source_offset, length);
        (new Uint8Array(target_dv.buffer, target_dv.byteOffset, target_dv.byteLength)).set(source, offset);
      }

      function endianess() {
        let uint32_a = new Uint32Array([0x11223344]);
        let uint8_a = new Uint8Array(uint32_a.buffer);
        if (uint8_a[0] === 0x44) return 4; // LITTLE_ENDIAN
        if (uint8_a[0] === 0x11) return 8; // BIG_ENDIAN
        return nil;
      }

      // Decodes the buffer, but when its bytes aren't valid in the encoding,
      // keeps them as they are and only labels them with that encoding: a
      // decoder that replaces what it can't read would lose binary data, and
      // CRuby's IO and StringIO hand back the bytes they were given.
      function decode_buffer(buffer, encoding) {
        try {
          return encoding['$decode!'](buffer);
        } catch {
          // A slice can stop in the middle of a multi-byte character, which a
          // fatal decoder reads as invalid: drop that tail, at most three
          // bytes, and decode what is complete.
          let size = buffer.$size();
          for (let drop = 1; drop <= 3 && drop < size; drop++) {
            try {
              return encoding['$decode!'](buffer.$slice(0, size - drop));
            } catch {
              // the tail isn't the problem, keep looking
            }
          }
          // The bytes aren't in that encoding at all, so keep them and only
          // label them, as CRuby's IO and StringIO do with binary data.
          let string = #{::Encoding::BINARY}.$decode(buffer);
          Opal.set_encoding(string, encoding.$name());
          return string;
        }
      }

      // Bit-operation guards shared by &, |, ^ and their bang versions: the
      // mask must be a buffer with bytes, and a mask overlapping the
      // destination in the same memory is refused (except when the
      // destination is empty - CRuby's rule).
      function check_mask(target, mask) {
        if (!mask['$is_a?'](#{Buffer})) $raise(Opal.TypeError, 'wrong argument type ' + mask.$class().$to_s().toString() + ' (expected IO::Buffer)');
        check_valid(mask);
        if (ext(mask) === 0) $raise(#{Buffer::MaskError}, 'Zero-length mask given!');
        if (ext(target) === 0) return;
        if (target.root === mask.root) {
          let ta = get_dv(target), ma = get_dv(mask);
          let a0 = ta.byteOffset, a1 = a0 + ta.byteLength;
          let b0 = ma.byteOffset, b1 = b0 + ma.byteLength;
          if (a0 < b1 && b0 < a1) $raise(#{Buffer::MaskError}, 'Mask overlaps source buffer!');
        }
      }
    }
  class Buffer
    # for Opal internal use see "methods for Opal convenience" below

    # Types that can be requested from the buffer:
    #
    # :U8: unsigned integer, 1 byte
    # :S8: signed integer, 1 byte
    # :u16: unsigned integer, 2 bytes, little-endian
    # :U16: unsigned integer, 2 bytes, big-endian
    # :s16: signed integer, 2 bytes, little-endian
    # :S16: signed integer, 2 bytes, big-endian
    # :u32: unsigned integer, 4 bytes, little-endian
    # :U32: unsigned integer, 4 bytes, big-endian
    # :s32: signed integer, 4 bytes, little-endian
    # :S32: signed integer, 4 bytes, big-endian
    # :u64: unsigned integer, 8 bytes, little-endian
    # :U64: unsigned integer, 8 bytes, big-endian
    # :s64: signed integer, 8 bytes, little-endian
    # :S64: signed integer, 8 bytes, little-endian
    # :f32: float, 4 bytes, little-endian
    # :F32: float, 4 bytes, big-endian
    # :f64: double, 8 bytes, little-endian
    # :F64: double, 8 bytes, big-endian

    include Comparable

    class AccessError < ::StandardError; end
    class LockedError < ::StandardError; end
    class InvalidatedError < ::RuntimeError; end
    class MaskError < ::ArgumentError; end

    DEFAULT_SIZE = 65536
    PAGE_SIZE = 4096
    MAP_ALIGNMENT = 4096
    VERSION = 4

    EXTERNAL = 1
    INTERNAL = 2
    MAPPED = 4
    SHARED = 8
    PRIVATE = 64
    READONLY = 128

    LITTLE_ENDIAN = 4
    BIG_ENDIAN = 8
    NETWORK_ENDIAN = 8
    HOST_ENDIAN = `endianess()`

    %x{
      // `data_view` answers the bytes the buffer is looking at: a Storage's
      // allocation, or the window a Slice resolves to in its source. That is
      // what the corelib decoders, IO and StringIO read off a buffer, so a
      // view has to resolve rather than carry a window of its own; only a
      // view pays for building one.
      Object.defineProperty(self.$$prototype, 'data_view', {
        configurable: true,
        get: function () {
          if (this.src === nil || this.src == null) return this.$$data_view;
          let r = try_get_bytes(this);
          if (r === null || r.dv === null) return null;
          return new DataView(r.dv.buffer, r.dv.byteOffset + r.off, r.size);
        }
      });
    }

    class << self
      def new(*args)
        # Ruby 4.1: IO::Buffer.new builds a Storage; the subclasses use the
        # plain Class#new.
        if self == ::IO::Buffer
          ::IO::Buffer::Storage.new(*args)
        else
          super
        end
      end

      def for(string, &block)
        # Ruby docs: Creates a zero-copy IO::Buffer from the given string's memory.
        # Opal: JS strings can't be viewed byte-wise, so we copy the bytes.
        # Ruby 4.1: the answer is a Storage that does not own its memory (an
        # external buffer, labelled EXTERNAL READONLY SLICE, #source answers
        # the String); readonly? is true even for an unfrozen String.
        %x{
          if (!string.$$is_string) string = Opal.coerce_to(string, Opal.String, 'to_str');
          let bytes = new Uint8Array(string.$bytes());
          let buf = #{Storage}.$allocate();
          buf.$$data_view = new DataView(bytes.buffer);
          buf.flags = #{READONLY} | #{EXTERNAL};
          buf.src = string;
          buf.vbase = 0;
          buf.vsize = bytes.length;
          buf.root = buf;
          buf.lock_count = 0;
          if (block !== nil) {
            // CRuby's block form releases the buffer again after the block.
            try {
              return block(buf);
            } finally {
              buf.$$data_view = null;
              buf.src = nil;
              buf.flags = 0;
              buf.vsize = 0;
            }
          }
          return buf;
        }
      end

      def map(file, size = nil, offset = 0, flags = READONLY)
        # Create a IO::Buffer for reading from file by memory-mapping the file.
        # file should be a File instance, opened for reading.
        raise(NotImplementedError, 'IO::Buffer#map is not supported!')
      end

      def size_of(buffer_type)
        # Returns the size of the given buffer type(s) in bytes.
        %x{
          let size = 0;
          if (buffer_type.$$is_array) {
            for (const type of buffer_type) {
              size += size_map.get(type.$to_s().toString());
            }
          } else {
            size = size_map.get(buffer_type.$to_s().toString());
          }
          return size;
        }
      end

      def for_dataview(data_view)
        # Opal internal (::for for JavaScript memory): a Storage that
        # references memory it did not allocate, the 4.1 answer of an
        # EXTERNAL buffer. The platform seams hand out ArrayBuffers - a
        # Net::HTTP body, for one - and this is what wraps one so that the
        # buffer readers can label its bytes.
        %x{
          let buf = #{Storage}.$allocate();
          buf.$$data_view = data_view;
          buf.flags = #{EXTERNAL};
          buf.src = nil;
          buf.vbase = 0;
          buf.vsize = data_view.byteLength;
          buf.root = buf;
          buf.lock_count = 0;
          return buf;
        }
      end

      def string(length, &block)
        # Creates a new string of the given length and yields a buffer to the
        # block, which is expected to write to it; the string is returned.
        %x{
          if (!length.$$is_number) $raise(Opal.ArgumentError, 'length must be a numer');
          if (length < 0) $raise(Opal.ArgumentError, 'length must be >= 0');
          // We assume length is in bytes.
          let buffer = #{Storage}.$new(length);
          if (block !== nil) block(buffer);
          return buffer.$get_string();
        }
      end
    end

    def initialize(size = DEFAULT_SIZE, flags = 0)
      %x{
        if ((self.lock_count || 0) > 0) $raise(#{LockedError}, 'Cannot initialize locked buffer!');
        if (typeof flags !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (flags < 0) $raise(Opal.ArgumentError, "Flags can't be negative!");
        if (typeof size !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (size < 0) $raise(Opal.ArgumentError, "Size can't be negative!");
        // CRuby's io_buffer_flags_for_new: a zero-size buffer keeps no
        // allocation flags and no checks; otherwise the allocation mode is
        // inferred (mapping flags imply a mapping, else size decides), and
        // conflicting combinations are refused with CRuby's messages.
        const ALLOC = #{INTERNAL} | #{MAPPED};
        const MAPPING = #{SHARED} | #{PRIVATE} | #{MAPPED};
        let fl = flags;
        if (size === 0) {
          fl = 0;
        } else {
          if (!(fl & ALLOC)) {
            if (fl & MAPPING) fl |= #{MAPPED};
            else fl |= (size >= #{PAGE_SIZE}) ? #{MAPPED} : #{INTERNAL};
          }
          if ((fl & ALLOC) === ALLOC)
            $raise(Opal.ArgumentError, "Flags can't include both IO::Buffer::INTERNAL and IO::Buffer::MAPPED!");
          if (fl & #{EXTERNAL})
            $raise(Opal.ArgumentError, "IO::Buffer::EXTERNAL can't be used with IO::Buffer.new!");
          if ((fl & MAPPING) && (fl & ALLOC) !== #{MAPPED})
            $raise(Opal.ArgumentError, "IO::Buffer::SHARED and IO::Buffer::PRIVATE require IO::Buffer::MAPPED!");
          if ((fl & #{SHARED}) && (fl & #{PRIVATE}))
            $raise(Opal.ArgumentError, "Flags can't include both IO::Buffer::SHARED and IO::Buffer::PRIVATE!");
          fl &= ALLOC | #{SHARED} | #{PRIVATE} | #{READONLY};
        }
        self.flags = fl;
        // A zero-size storage references no memory: null? answers true.
        self.$$data_view = (size === 0) ? null : new DataView(new ArrayBuffer(size));
        self.src = nil;
        self.vbase = 0;
        self.vsize = size;
        self.root = self;
        self.lock_count = 0;
        return nil;
      }
    end

    #
    # special properties of the buffer
    #

    def readonly?
      # A read-only buffer: the flag, or a frozen source in its chain
      # (CRuby's io_buffer_readonly_p).
      `readonly_p(self) ? true : false`
    end

    def locked?
      # A view is locked when its storage is locked; locking is counted, so
      # a nested locked {} does not raise.
      `(((self.root.lock_count) || 0) > 0) ? true : false`
    end

    def null?
      # True when the buffer references no memory: after #free or #transfer,
      # or when a view's range no longer fits its storage.
      `is_null(self) ? true : false`
    end

    def valid?
      # A freed or transferred buffer is still a valid (empty) object; only
      # a view whose range no longer fits its source is invalidated, and
      # shrinking it back into range validates it again.
      `!is_invalidated(self) ? true : false`
    end

    def empty?
      # If the buffer has 0 size
      size == 0
    end

    def source
      # The source of a view: the storage or String it views; nil for a
      # Storage, which owns its memory. An invalid view keeps its source.
      `self.src === undefined ? nil : self.src`
    end

    def advance(amount)
      # Move the start of a view forward by amount bytes; the source is not
      # changed. Only non-owning buffers can advance: an owning one answers
      # IO::Buffer::AccessError.
      %x{
        if (self.$$frozen) Opal.deny_frozen_access(self);
        if (typeof amount !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (amount < 0) $raise(Opal.ArgumentError, "Amount can't be negative!");
        if (owning_p(self)) $raise(#{AccessError}, 'Cannot advance an owning buffer!');
        check_valid(self);
        if (amount > ext(self)) $raise(Opal.ArgumentError, 'Advance amount exceeds buffer size!');
        self.vbase += amount;
        self.vsize -= amount;
        return self;
      }
    end

    #
    # logical operators
    #

    def ~
      # Generate a new buffer the same size as the source by applying the binary NOT
      # operation to the source.
      %x{
        check_readable(self);
        let out = #{Storage}.$new(ext(self));
        op_not(self, out, ext(out));
        return out;
      }
    end

    def not!
      # Modify the source buffer in place by applying the binary NOT operation to the source.
      %x{
        check_writable(self);
        op_not(self, self, ext(self));
        return self;
      }
    end

    def &(mask)
      # Generate a new buffer the same size as the source by applying the binary AND
      # operation to the source, using the mask, repeating as necessary.
      %x{
        check_readable(self);
        check_mask(self, mask);
        let out = #{Storage}.$new(ext(self));
        op_and(self, out, ext(out), mask);
        return out;
      }
    end

    def and!(mask)
      # Modify the source buffer in place by applying the binary AND
      # operation to the source, using the mask, repeating as necessary.
      %x{
        check_writable(self);
        check_mask(self, mask);
        op_and(self, self, ext(self), mask);
        return self;
      }
    end

    def |(mask)
      # Generate a new buffer the same size as the source by applying the binary OR
      # operation to the source, using the mask, repeating as necessary.
      %x{
        check_readable(self);
        check_mask(self, mask);
        let out = #{Storage}.$new(ext(self));
        op_or(self, out, ext(out), mask);
        return out;
      }
    end

    def or!(mask)
      # Modify the source buffer in place by applying the binary OR
      # operation to the source, using the mask.
      %x{
        check_writable(self);
        check_mask(self, mask);
        op_or(self, self, ext(self), mask);
        return self;
      }
    end

    def ^(mask)
      # Generate a new buffer the same size as the source by applying the binary XOR
      # operation to the source, using the mask, repeating as necessary.
      %x{
        check_readable(self);
        check_mask(self, mask);
        let out = #{Storage}.$new(ext(self));
        op_xor(self, out, ext(out), mask);
        return out;
      }
    end

    def xor!(mask)
      # Modify the source buffer in place by applying the binary XOR
      # operation to the source, using the mask, repeating as necessary.
      %x{
        check_writable(self);
        check_mask(self, mask);
        op_xor(self, self, ext(self), mask);
        return self;
      }
    end

    #
    # other methods
    #

    def <=>(other)
      # Buffers are compared by size and exact contents of the memory they are referencing using memcmp
      %x{
        let sz = self.vsize, osz = other.vsize;
        if (sz < osz) { return -1; }
        if (sz > osz) { return 1; }
        if (sz === 0) return 0;
        let a_dv = get_dv(self), b_dv = get_dv(other);
        for (let i = 0; i < sz; i++) {
          let a = a_dv.getUint8(i), b = b_dv.getUint8(i);
          if (a < b) { return -1; }
          if (a > b) { return 1; }
        }
        return 0;
      }
    end

    def clear(value = 0, offset = 0, length = nil)
      # Fill buffer with value, starting with offset and going for length bytes.
      %x{
        check_writable(self);
        offset = extract_offset(offset);
        length = bounds_for(self, offset, length);
        if (length === 0) return self;
        let dv = get_dv(self);
        let uint8_a = new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength);
        uint8_a.fill(value, offset, offset + length);
        return self;
      }
    end

    def copy(source, offset = 0, length = nil, source_offset = 0)
      # Efficiently copy from a source IO::Buffer into the buffer,
      # at offset using memcpy. For copying String instances, see set_string.
      %x{
        check_writable(self);
        if (!source['$is_a?'](#{Buffer})) $raise(Opal.TypeError, 'wrong argument type ' + source.$class().$to_s().toString() + ' (expected IO::Buffer)');
        check_valid(source);
        offset = extract_offset(offset);
        source_offset = extract_offset(source_offset);
        let ssize = ext(source);
        if (length === nil || length === undefined) length = ssize;
        length = extract_length(length);
        if (offset + length > ext(self) || source_offset + length > ssize)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        if (ssize === 0 || length === 0) return length;
        copy_dv(get_dv(source), get_dv(self), source_offset, offset, length);
        return length;
      }
    end

    def each(buffer_type, offset = 0, count = nil, &block)
      # Iterate over the buffer for the given buffer type from offset for
      # count elements, yielding the element's offset and value.
      return to_enum(:each, buffer_type, offset, count) unless block_given?
      %x{
        check_readable(self);
        offset = extract_offset(offset);
        let step = size_map.get(buffer_type.$to_s().toString());
        let size = ext(self);
        let dv = get_dv(self);
        if (count === nil || count === undefined) count = Math.floor((size - offset) / step);
        for (let n = 0; n < count; n++, offset += step) {
          if (offset + step > size)
            $raise(Opal.ArgumentError, 'Type extends beyond end of buffer! (offset=' + offset + ' > size=' + size + ')');
          let value = dv['get' + fun_map.get(buffer_type.$to_s().toString())](offset, is_le(buffer_type.$to_s().toString()));
          if (typeof(value) === 'bigint') { value = Number(value); }
          $yieldX(block, [offset, value]);
        }
        return self;
      }
    end

    def each_byte(offset = 0, count = nil, &block)
      # Iterate over the buffer one byte at a time from offset for count bytes.
      return to_enum(:each_byte, offset, count) unless block_given?
      %x{
        check_readable(self);
        offset = extract_offset(offset);
        let size = ext(self);
        let dv = get_dv(self);
        if (count === nil || count === undefined) count = size - offset;
        let end_pos = offset + count;
        for (let i = offset; i < end_pos; i++) {
          if (i >= size)
            $raise(Opal.ArgumentError, 'Type extends beyond end of buffer! (offset=' + i + ' > size=' + size + ')');
          $yield1(block, dv.getUint8(i));
        }
        return self;
      }
    end

    def get_raw_string(offset = 0, length = nil, encoding = nil, ensure_valid = false)
      # not a Ruby method, but used by IO
      %x{
        check_valid(self);
        let s = ext(self);
        offset = extract_offset(offset);
        if (length === nil || length === undefined) length = s - offset;
        length = extract_length(length);
        if (offset + length > s)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        if (encoding === nil) encoding = #{::Encoding::BINARY};
        // Nothing to decode, and a buffer that references no memory has no
        // window to hand the decoder: the answer is an empty String carrying
        // that encoding, boxed like the decoders answer one.
        if (s === 0) return $str('', encoding);
        if (offset === 0 && length === s) return decode_buffer(self, encoding);
        if (ensure_valid !== nil && ensure_valid !== false) {
          // Ensure the return of a valid last char when byte slicing the buffer with
          // a maximum of 16 tries, meaning to slice up to 16 bytes above limit.
          // Usually the JS TextDecoder is more forgiving than Ruby, so that specs,
          // that test for the splicing of 16 bytes above limit, unfortunately still fail.
          // Even though the TextDecoder may return earlier than Matz Ruby, in JS world
          // the last character is valid, in Matz Ruby world then possibly not.
          let max_len = Math.min(length + 16, s - offset);
          let invalid = true, res = nil;
          while (invalid && length < max_len) {
            try {
              res = encoding['$decode!'](self.$slice(offset, length));
              invalid = false;
            } catch (e) {
              $pop_exception(e);
              length += 1;
            }
          }
          if (res === nil) {
            // unable to read anything valid from the buffer
            return decode_buffer(self.$slice(offset, length), encoding);
          }
          return res;
        } else {
          return decode_buffer(self.$slice(offset, length), encoding);
        }
      }
    end

    def get_string(offset = 0, length = nil, encoding = nil)
      # Read a chunk or all of the buffer into a string, in the specified encoding.
      # If no encoding is provided Encoding::BINARY is used.
      %x{
        return self.$get_raw_string(offset, length, encoding)
      }
    end

    def get_value(buffer_type, offset)
      # Read from buffer a value
      %x{
        check_readable(self);
        offset = extract_offset(offset);
        let buffer_type_s = buffer_type.$to_s().toString();
        let size = ext(self);
        let width = size_map.get(buffer_type_s);
        if (offset + width > size)
          $raise(Opal.ArgumentError, 'Type extends beyond end of buffer! (offset=' + offset + ' > size=' + size + ')');
        let dv = get_dv(self);
        let val = dv['get' + fun_map.get(buffer_type_s)](offset, is_le(buffer_type_s));
        if (typeof(val) === 'bigint') { return Number(val); }
        return val;
      }
    end

    def get_values(buffer_types, offset)
      # Similar to get_value, except that it can handle multiple buffer types and returns an array of values.
      %x{
        let array = [];
        for (const buffer_type of buffer_types) {
          array.push(self.$get_value(buffer_type, offset));
          offset += size_map.get(buffer_type.$to_s().toString());
        }
        return array;
      }
    end

    def hexdump(offset = 0, length = nil, width = 16)
      # Returns a human-readable string representation of the buffer. The exact
      # format is subject to change; nil for a buffer that references no memory.
      %x{
        check_valid(self);
        let dv = get_dv(self);
        if (dv === null) return nil;
        offset = extract_offset(offset);
        let s = ext(self);
        if (length === nil || length === undefined) length = s - offset;
        length = extract_length(length);
        if (offset + length > s)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        if (width === nil || width === undefined) width = 16;
        if (typeof width !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (width < 1) $raise(Opal.ArgumentError, 'Width must be at least 1!');
        // CRuby's layout: (address) (space) (width slots of " %02x" or "   ")
        // (space) (ASCII preview, stopped at the first missing slot).
        let lines = [];
        let end_pos = offset + length;
        for (let line_off = offset; line_off < end_pos; line_off += width) {
          let slots = '';
          let ascii = '';
          for (let i = 0; i < width; i++) {
            let pos = line_off + i;
            if (pos < end_pos) {
              let b = dv.getUint8(pos);
              slots += ' ' + b.toString(16).padStart(2, '0');
              ascii += (b >= 32 && b < 127) ? String.fromCharCode(b) : '.';
            } else {
              slots += '   ';
            }
          }
          let addr = line_off.toString(16).padStart(8, '0');
          lines.push('0x' + addr + ' ' + slots + ' ' + ascii);
        }
        return lines.join('\n');
      }
    end

    def initialize_copy(orig)
      # dup of a Storage is a deep copy in fresh internal (or mapped, at
      # PAGE_SIZE or more) memory - an external, String-backed copy comes
      # back internal and writable, as CRuby's does; dup of a Slice copies
      # the view and shares the memory (CRuby's io_buffer_slice_initialize_copy).
      %x{
        let src = orig.src;
        if (src !== nil && src != null && !src.$$is_string) {
          self.flags = orig.flags;
          self.src = src;
          self.vbase = orig.vbase;
          self.vsize = orig.vsize;
          self.root = orig.root;
          self.lock_count = 0;
        } else {
          let size = orig.vsize;
          let dv = get_dv(orig);
          if (size === 0 || dv === null) {
            self.$$data_view = null;
            self.flags = 0;
          } else {
            let u8 = new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength);
            self.$$data_view = new DataView(u8.slice().buffer);
            self.flags = (size >= #{PAGE_SIZE}) ? #{MAPPED} : #{INTERNAL};
          }
          self.src = nil;
          self.vbase = 0;
          self.vsize = size;
          self.root = self;
          self.lock_count = 0;
        }
        return self;
      }
    end

    def inspect
      # #<IO::Buffer::Storage 0x000000010198ccd8+11 INTERNAL>
      %x{
        let header = buf_header(self);
        // A buffer that references no memory (freed, transferred, or a view
        // whose storage moved on) answers the header alone.
        if (is_null(self) || is_invalidated(self)) return header;
        return header + '\n' + self.$hexdump().toString();
      }
    end

    def display(io = $stdout)
      # Write the header and hexdump of the buffer to io; nil is returned.
      %x{
        let out = buf_header(self);
        if (!(is_null(self) || is_invalidated(self))) out += '\n' + self.$hexdump().toString();
        io.$write(out);
        return nil;
      }
    end

    def locked(&block)
      %x{
        check_valid(self);
        self.root.lock_count = (self.root.lock_count || 0) + 1;
        try {
          return block();
        } finally {
          self.root.lock_count--;
        }
      }
    end

    def pread(io, from, offset = nil, length = nil)
      # Read at most length bytes from the io at the file position from, in ONE
      # read operation, into the buffer starting at the buffer offset; the
      # number of bytes read is the answer (a short read is answered as is).
      %x{
        check_writable(self);
        io = as_io(io);
        if (typeof from !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (offset === nil || offset === undefined) offset = 0;
        offset = extract_offset(offset);
        length = bounds_for(self, offset, length);
        let string = io.$pread(length, from);
        if (string === nil || string === undefined) return 0;
        let bytes = string.$bytesize();
        self.$set_string(string, offset, bytes);
        return bytes;
      }
    end

    def pwrite(io, from, offset = nil, length = nil)
      # Write at most length bytes from the buffer starting at the buffer
      # offset into the io at the file position from, in ONE write operation;
      # the number of bytes written is the answer.
      %x{
        check_readable(self);
        io = as_io(io);
        if (typeof from !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (offset === nil || offset === undefined) offset = 0;
        offset = extract_offset(offset);
        length = bounds_for(self, offset, length);
        io.$pwrite(self.$get_raw_string(offset, length), from);
        return length;
      }
    end

    def read(io, offset = nil, length = nil)
      # Read at most length bytes from the io, in ONE read operation, into the
      # buffer starting at the buffer offset; the number of bytes read is the
      # answer (a short read or an EOF is answered as is, EOF being 0).
      %x{
        check_writable(self);
        io = as_io(io);
        if (offset === nil || offset === undefined) offset = 0;
        offset = extract_offset(offset);
        length = bounds_for(self, offset, length);
        let string = io.$read(length);
        if (string === nil || string === undefined) return 0;
        let bytes = string.$bytesize();
        self.$set_string(string, offset, bytes);
        return bytes;
      }
    end

    def set_string(string, offset = 0, length = nil, source_offset = nil)
      # Efficiently copy from a source String into the buffer, at offset using memcpy.
      # Ruby does a byte copy from the C string to the buffer, with the C string most likely
      # being UTF8 encoded. So we do the same, asuming UTF8 for Ruby compatibility,
      # although JavaScript is using UTF16. Efficiently here only happens for UTF8 anyway.
      %x{
        check_writable(self);
        if (!string.$$is_string) string = Opal.coerce_to(string, Opal.String, 'to_str');
        if (source_offset === nil || source_offset === undefined) source_offset = 0;
        source_offset = extract_offset(source_offset);
        offset = extract_offset(offset);
        let bytes = string.$bytes();
        if (length === nil || length === undefined) length = bytes.length - source_offset;
        length = extract_length(length);
        if (offset + length > ext(self) || source_offset + length > bytes.length)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        if (length > 0) {
          let dv = get_dv(self);
          let src = new Uint8Array(bytes).subarray(source_offset, source_offset + length);
          (new Uint8Array(dv.buffer, dv.byteOffset, dv.byteLength)).set(src, offset);
        }
        return length;
      }
    end

    def set_value(buffer_type, offset, value)
      # Write to a buffer a value of type at off
      %x{
        check_writable(self);
        offset = extract_offset(offset);
        let buffer_type_s = buffer_type.$to_s().toString();
        let size = ext(self);
        let width = size_map.get(buffer_type_s);
        if (offset + width > size)
          $raise(Opal.ArgumentError, 'Type extends beyond end of buffer! (offset=' + offset + ' > size=' + size + ')');
        let fun = 'set' + fun_map.get(buffer_type_s);
        if (fun[3] === 'B') { value = BigInt(value); }
        let dv = get_dv(self);
        dv[fun](offset, value, is_le(buffer_type_s));
        return offset + size_map.get(buffer_type_s);
      }
    end

    def set_values(buffer_types, offset, values)
      # Write values of buffer_types at offset to the buffer. buffer_types should be an array
      # of symbols as described in get_value. values should be an array of values to write.
      %x{
        check_writable(self);
        if (!buffer_types.$$is_array) $raise(Opal.ArgumentError, 'Argument buffer_types must be an array!');
        if (!values.$$is_array) $raise(Opal.ArgumentError, 'Argument values must be an array!');
        if (buffer_types.length !== values.length) $raise(Opal.ArgumentError, 'Arrays buffer_types and values must have the same length!');
        for (let idx = 0; idx < buffer_types.length; idx++) {
          offset = self.$set_value(buffer_types[idx], offset, values[idx]);
        }
        return offset;
      }
    end

    def size
      # Returns the logical size of the buffer: the size it was given at
      # creation, resize or slice - the old size of an invalidated view too.
      `self.vsize`
    end

    def slice(offset = 0, length = nil)
      # Produce another IO::Buffer which is a slice (or view into) the current one
      # starting at offset bytes and going for length bytes.
      %x{
        check_valid(self);
        offset = extract_offset(offset);
        let s = ext(self);
        if (length === nil || length === undefined) length = s - offset;
        length = extract_length(length);
        if (offset + length > s)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        return new_slice(self, offset, length);
      }
    end

    def to_s
      inspect
    end

    def values(buffer_type, offset = 0, count = nil)
      # Returns an array of values of buffer_type starting from offset.
      %x{
        check_readable(self);
        offset = extract_offset(offset);
        let array = [];
        let buffer_type_s = buffer_type.$to_s().toString();
        let step = size_map.get(buffer_type_s);
        let size = ext(self);
        if (count === nil || count === undefined) count = Math.floor((size - offset) / step);
        while (count > 0) {
          if (offset + step > size)
            $raise(Opal.ArgumentError, 'Type extends beyond end of buffer! (offset=' + offset + ' > size=' + size + ')');
          array.push(self.$get_value(buffer_type, offset));
          offset += step;
          count -= 1;
        }
        return array;
      }
    end

    def write(io, offset = nil, length = nil)
      # Write at most length bytes from the buffer starting at the buffer
      # offset into the io, in ONE write operation; the number of bytes
      # written is the answer.
      %x{
        check_readable(self);
        io = as_io(io);
        if (offset === nil || offset === undefined) offset = 0;
        offset = extract_offset(offset);
        length = bounds_for(self, offset, length);
        io.$write(self.$get_raw_string(offset, length));
        return length;
      }
    end

    def bit_count(offset = 0, length = nil)
      # Count the set bits of the (range of the) buffer.
      %x{
        check_readable(self);
        offset = extract_offset(offset);
        let size = ext(self);
        if (length === nil || length === undefined) length = size - offset;
        length = extract_length(length);
        if (offset + length > size)
          $raise(Opal.ArgumentError, 'Specified offset+length is bigger than the buffer size!');
        let dv = get_dv(self);
        let count = 0;
        for (let i = 0; i < length; i++) {
          let b = dv.getUint8(offset + i);
          while (b) { count += b & 1; b >>>= 1; }
        }
        return count;
      }
    end

    #
    # methods for Opal convenience and speed
    # these methods do not check Buffer state or validate anything
    #

    def get_byte(offset)
      `(get_dv(self)).getUint8(offset)`
    end

    def set_byte(offset, value)
      `(get_dv(self)).setUint8(offset, value)`
    end
  end

  class Buffer::Storage < ::IO::Buffer
    def external?
      # The buffer is external if it references memory not allocated by the
      # buffer itself - the String-backed answer of ::for.
      `(self.flags & #{EXTERNAL}) > 0`
    end

    def internal?
      # The buffer references memory allocated by itself: neither external
      # nor mapped. Internal buffers can be resized, which invalidates the
      # views that no longer fit.
      `(self.flags & (#{EXTERNAL} | #{MAPPED})) === 0`
    end

    def mapped?
      # A buffer of PAGE_SIZE bytes or more is reported as mapped, as CRuby
      # allocates those with a page mapping. (Opal has no mmap: the flag is
      # bookkeeping only.)
      `(self.flags & #{MAPPED}) > 0`
    end

    def private?
      # Modifications are not replicated to an underlying file mapping.
      `(self.flags & #{PRIVATE}) > 0`
    end

    def shared?
      # The memory may be shared with other processes.
      `(self.flags & #{SHARED}) > 0`
    end

    def resize(new_size)
      # Resizes the storage to new_size bytes, preserving its content. The
      # views of it keep their offsets: those that no longer fit become
      # invalid, and the storage's flags stay as they were (CRuby does not
      # re-derive internal/mapped on resize).
      %x{
        if (self.$$frozen) Opal.deny_frozen_access(self);
        check_valid(self);
        if (typeof new_size !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (new_size < 0) $raise(Opal.ArgumentError, "Size can't be negative!");
        if ((self.lock_count || 0) > 0) $raise(#{LockedError}, 'Cannot resize locked buffer!');
        if ((self.flags & #{EXTERNAL}) > 0) $raise(#{AccessError}, 'Cannot resize external buffer!');
        let old = self.vsize;
        if (new_size !== old) {
          let old_dv = get_dv(self);
          self.$$data_view = (new_size === 0) ? null : new DataView(new ArrayBuffer(new_size));
          if (self.$$data_view !== null && old_dv !== null)
            copy_dv(old_dv, self.$$data_view, 0, 0, Math.min(old, new_size));
          self.vsize = new_size;
        }
        return self;
      }
    end

    def free
      # Release the buffer's memory: the buffer becomes a null but stays a
      # valid (empty) object, and the views that no longer fit are
      # invalidated (all of them, since nothing fits in nothing).
      %x{
        if (self.$$frozen) Opal.deny_frozen_access(self);
        if ((self.lock_count || 0) > 0) $raise(#{LockedError}, 'Buffer is locked!');
        self.$$data_view = null;
        self.src = nil;
        self.flags = 0;
        self.vbase = 0;
        self.vsize = 0;
        self.lock_count = 0;
        return self;
      }
    end

    def transfer
      # Transfers the memory to a new Storage: the current buffer becomes
      # null (but still valid) and its views go with the memory. An external
      # buffer hands over its view of the source, so the answer is external
      # and read-only like the original.
      %x{
        if (self.$$frozen) Opal.deny_frozen_access(self);
        if ((self.lock_count || 0) > 0) $raise(#{LockedError}, 'Cannot transfer ownership of locked buffer!');
        if (is_null(self)) $raise(#{AccessError}, 'Buffer has been freed!');
        let out = #{Storage}.$allocate();
        out.$$data_view = self.$$data_view;
        out.flags = self.flags;
        out.src = self.src;
        out.vbase = self.vbase;
        out.vsize = self.vsize;
        out.root = out;
        out.lock_count = 0;
        self.$$data_view = null;
        self.src = nil;
        self.flags = 0;
        self.vbase = 0;
        self.vsize = 0;
        self.lock_count = 0;
        return out;
      }
    end
  end

  class Buffer::Slice < ::IO::Buffer
    def resize(new_size)
      # A view may shrink or grow within its source, but not past it - and
      # the bound is the source's CURRENT size, so shrinking the source
      # first narrows what the view can grow to. Validating the requested
      # range rather than the current one is what lets a view that the
      # source invalidated become valid again.
      %x{
        if (self.$$frozen) Opal.deny_frozen_access(self);
        if (typeof new_size !== 'number') $raise(Opal.TypeError, 'not an Integer');
        if (new_size < 0) $raise(Opal.ArgumentError, "Size can't be negative!");
        if (try_get_bytes(self.src) === null) $raise(#{InvalidatedError}, 'Buffer is invalid!');
        let source_size = self.src.vsize;
        if (self.vbase > source_size) $raise(#{InvalidatedError}, 'Buffer is invalid!');
        if (new_size > source_size - self.vbase)
          $raise(Opal.ArgumentError, 'Resized slice exceeds its source buffer!');
        self.vsize = new_size;
        return self;
      }
    end
  end
end
