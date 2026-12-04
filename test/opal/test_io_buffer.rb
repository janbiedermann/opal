# frozen_string_literal: false

require 'tempfile'
require 'stringio'
require 'io/buffer'

class TestIOBuffer < Test::Unit::TestCase
  def assert_negative(value)
    assert(value < 0, "Expected #{value} to be negative!")
  end

  def assert_positive(value)
    assert(value > 0, "Expected #{value} to be positive!")
  end

  def hello_world_tempfile(repeats = 1)
    io = Tempfile.new
    repeats.times do
      io.write("Hello World")
    end
    io.seek(0)

    yield io
  ensure
    io&.close!
  end

  def header(buffer)
    buffer.inspect.split("\n").first
  end

  #
  # constants and the Ruby 4.1 class split
  #

  def test_flags
    assert_equal 1, IO::Buffer::EXTERNAL
    assert_equal 2, IO::Buffer::INTERNAL
    assert_equal 4, IO::Buffer::MAPPED
    assert_equal 8, IO::Buffer::SHARED
    assert_equal 64, IO::Buffer::PRIVATE
    assert_equal 128, IO::Buffer::READONLY
  end

  def test_page_and_version_constants
    assert_equal 4096, IO::Buffer::PAGE_SIZE
    assert_equal IO::Buffer::PAGE_SIZE, IO::Buffer::MAP_ALIGNMENT
    assert_equal 4, IO::Buffer::VERSION
    assert_equal 65536, IO::Buffer::DEFAULT_SIZE
    # LOCKED is gone in Ruby 4.1: a lock is a count on the storage, not a flag.
    refute IO::Buffer.const_defined?(:LOCKED)
  end

  def test_error_classes
    assert IO::Buffer::AccessError.ancestors.include?(StandardError)
    assert IO::Buffer::LockedError.ancestors.include?(StandardError)
    assert IO::Buffer::InvalidatedError.ancestors.include?(RuntimeError)
    assert IO::Buffer::MaskError.ancestors.include?(ArgumentError)
  end

  def test_storage_and_slice_classes
    # Ruby 4.1: ::new AND ::for answer a Storage (a ::for one is external and
    # non-owning, labelled SLICE); only #slice answers a Slice.
    assert_equal IO::Buffer::Storage, IO::Buffer.new(4).class
    assert_equal IO::Buffer::Storage, IO::Buffer::Storage.new(4).class
    assert_equal IO::Buffer::Storage, IO::Buffer.for("test").class
    assert_equal IO::Buffer::Slice, IO::Buffer.new(4).slice(0, 2).class
    assert IO::Buffer::Storage.ancestors.include?(IO::Buffer)
    assert IO::Buffer::Slice.ancestors.include?(IO::Buffer)
    refute IO::Buffer.for("test").is_a?(IO::Buffer::Slice)
  end

  # Slice has no ownership: free and transfer are Storage methods.
  def test_slice_has_no_free_or_transfer
    slice = IO::Buffer.new(8).slice(0, 4)
    assert_raise(NoMethodError) { slice.free }
    assert_raise(NoMethodError) { slice.transfer }
  end

  def test_endian
    assert_equal 4, IO::Buffer::LITTLE_ENDIAN
    assert_equal 8, IO::Buffer::BIG_ENDIAN
    assert_equal 8, IO::Buffer::NETWORK_ENDIAN

    assert [IO::Buffer::LITTLE_ENDIAN, IO::Buffer::BIG_ENDIAN].include?(IO::Buffer::HOST_ENDIAN)
  end

  #
  # storage creation and flags
  #

  def test_default_size
    assert_equal IO::Buffer::DEFAULT_SIZE, IO::Buffer.new.size
  end

  def test_new_internal
    buffer = IO::Buffer.new(1024)
    assert_equal 1024, buffer.size
    refute buffer.external?
    assert buffer.internal?
    refute buffer.mapped?
    refute buffer.readonly?
    refute buffer.null?
    refute buffer.empty?
    refute buffer.locked?
    assert buffer.valid?
  end

  # CRuby allocates a page mapping at PAGE_SIZE or more; Opal only models
  # the flags.
  def test_new_mapped_at_page_size
    buffer = IO::Buffer.new(4096)
    assert buffer.mapped?
    refute buffer.internal?
    refute buffer.private?
    refute buffer.shared?
  end

  def test_new_forced_mapped
    buffer = IO::Buffer.new(1024, IO::Buffer::MAPPED)
    assert buffer.mapped?
    refute buffer.internal?
  end

  def test_new_readonly
    buffer = IO::Buffer.new(128, IO::Buffer::READONLY)
    assert buffer.readonly?

    error = assert_raise(IO::Buffer::AccessError) { buffer.set_string("!") }
    assert_equal 'Buffer is not writable!', error.message
  end

  def test_new_private
    buffer = IO::Buffer.new(4096, IO::Buffer::PRIVATE)
    assert buffer.private?
    refute buffer.shared?
  end

  def test_new_negative_size
    error = assert_raise(ArgumentError) { IO::Buffer.new(-1) }
    assert_equal "Size can't be negative!", error.message
  end

  def test_new_negative_flags
    error = assert_raise(ArgumentError) { IO::Buffer.new(4, -1) }
    assert_equal "Flags can't be negative!", error.message
  end

  def test_new_zero_is_null
    buffer = IO::Buffer.new(0)
    assert buffer.null?
    assert buffer.empty?
    assert_equal 0, buffer.size
    assert_equal "", buffer.get_string
  end

  def test_free
    buffer = IO::Buffer.new(4)
    buffer.free
    assert buffer.null?
    assert_equal 0, buffer.size
    # A freed buffer is still a valid empty object, and holds no lock.
    assert buffer.valid?
    refute buffer.locked?
    assert_includes header(buffer), "NULL"
  end

  def test_free_on_locked_raises
    buffer = IO::Buffer.new(8)
    error = assert_raise(IO::Buffer::LockedError) { buffer.locked { buffer.free } }
    assert_equal 'Buffer is locked!', error.message
  end

  def test_transfer
    buffer = IO::Buffer.new(16)
    buffer.set_string("Hello World")
    transferred = buffer.transfer
    assert_equal IO::Buffer::Storage, transferred.class
    assert_equal "Hello World", transferred.get_string(0, 11)
    assert buffer.null?
    assert buffer.valid?
  end

  def test_transfer_invalidates_views
    buffer = IO::Buffer.new(16)
    buffer.set_string("Hello World")
    slice = buffer.slice
    transferred = buffer.transfer
    assert_equal IO::Buffer::Slice, slice.class
    assert_raise(IO::Buffer::InvalidatedError) { slice.get_string }
    assert_equal "Hello World", transferred.get_string(0, 11)
  end

  #
  # ::for and ::string
  #

  def test_string_mapped
    string = "Hello World"
    buffer = IO::Buffer.for(string)
    # Ruby 4.1: even an unfrozen String gives a read-only external view.
    assert buffer.readonly?
    assert_equal string, buffer.source
    assert_includes header(buffer), "EXTERNAL READONLY SLICE"
    # An external buffer can advance (it does not own its memory).
    assert_equal "ello World", buffer.advance(1).get_string
  end

  def test_string_mapped_free
    buffer = IO::Buffer.for("test")
    buffer.free
    assert buffer.null?
    assert buffer.valid?
    assert_nil buffer.source
  end

  def test_string_backed_cannot_resize
    buffer = IO::Buffer.for("test")
    error = assert_raise(IO::Buffer::AccessError) { buffer.resize(2) }
    assert_equal 'Cannot resize external buffer!', error.message
  end

  def test_string_mapped_frozen
    string = "Hello World".freeze
    buffer = IO::Buffer.for(string)
    assert buffer.readonly?
  end

  def test_string_mapped_block
    string = "Hello World"
    answer = IO::Buffer.for(string) do |buffer|
      assert buffer.readonly?
      :yielded
    end
    assert_equal :yielded, answer
  end

  def test_non_string_for
    not_string = Object.new
    error = assert_raise(TypeError) { IO::Buffer.for(not_string) }
    assert_equal 'no implicit conversion of Object into String', error.message
  end

  def test_string_creation
    result = IO::Buffer.string(12) do |buffer|
      assert_equal IO::Buffer::Storage, buffer.class
      refute buffer.readonly?
      buffer.set_string("Hello World!")
    end

    assert_equal "Hello World!", result
  end

  def test_string_negative
    assert_raise(ArgumentError) do
      IO::Buffer.string(-1)
    end
  end

  #
  # views: slice, source, advance
  #

  def test_slice
    buffer = IO::Buffer.new(128)
    slice = buffer.slice(8, 32)
    slice.set_string("Hello World")
    assert_equal("Hello World", buffer.get_string(8, 11))
  end

  def test_slice_arguments
    buffer = IO::Buffer.for("Hello World")

    slice = buffer.slice
    assert_equal "Hello World", slice.get_string

    slice = buffer.slice(2)
    assert_equal("llo World", slice.get_string)
  end

  def test_slice_bounds_errors
    buffer = IO::Buffer.new(128)

    error = assert_raise(ArgumentError) { buffer.slice(128, 10) }
    assert_equal 'Specified offset+length is bigger than the buffer size!', error.message

    error = assert_raise(ArgumentError) { buffer.slice(-10, 10) }
    assert_equal "Offset can't be negative!", error.message
  end

  def test_slice_of_external_labels
    # A slice of a String-backed buffer drops the EXTERNAL label.
    buffer = IO::Buffer.for("abcdef")
    slice = buffer.slice(1, 3)
    assert_equal IO::Buffer::Slice, slice.class
    assert_includes header(slice), "READONLY SLICE"
    refute_includes header(slice), "EXTERNAL"
    assert_equal "bcd", slice.get_string
    assert_equal "cd", slice.advance(1).get_string
  end

  def test_slice_readonly_inherited
    hello = %w"Hello World".join(" ").freeze
    buffer = IO::Buffer.for(hello)
    slice = buffer.slice
    assert_predicate slice, :readonly?
    assert_raise(IO::Buffer::AccessError) do
      slice.set_string("Adios", 0, 5)
    end
    assert_equal "Hello World", hello
  end

  def test_slice_source
    buffer = IO::Buffer.new(8)
    parent = buffer.slice(1, 6)
    child = parent.slice(1, 4)
    assert_nil buffer.source
    assert_equal buffer, parent.source
    assert_equal parent, child.source
    assert_equal "test", IO::Buffer.for("test").source
  end

  def test_advance_a_view
    buffer = IO::Buffer.for("test")
    source = buffer.source

    assert_same buffer, buffer.advance(1)
    assert_equal 3, buffer.size
    assert_equal "est", buffer.get_string
    assert_same source, buffer.source
    assert_equal "test", source
  end

  def test_advance_nested_slices
    buffer = IO::Buffer.for("abcdef")
    parent = buffer.slice(1, 5)
    child = parent.slice(1, 4)

    child.advance(2)

    assert_equal "ef", child.get_string
    assert_equal "bcdef", parent.get_string
    assert_equal "abcdef", buffer.get_string
  end

  def test_advance_full_size
    buffer = IO::Buffer.for("test")
    buffer.advance(buffer.size)
    assert buffer.valid?
    assert buffer.empty?
    assert_equal "", buffer.get_string
  end

  def test_advance_rejects_owning_buffer
    buffer = IO::Buffer.new(4)
    error = assert_raise(IO::Buffer::AccessError) { buffer.advance(1) }
    assert_equal 'Cannot advance an owning buffer!', error.message
    assert_equal 4, buffer.size
    # dup of an external buffer owns a copy, so it too cannot advance.
    copy = IO::Buffer.for("test").dup
    assert_raise(IO::Buffer::AccessError) { copy.advance(1) }
  end

  def test_advance_rejects_bad_amounts
    buffer = IO::Buffer.for("test")

    error = assert_raise(ArgumentError) { buffer.advance(-1) }
    assert_equal "Amount can't be negative!", error.message
    error = assert_raise(ArgumentError) { buffer.advance(5) }
    assert_equal 'Advance amount exceeds buffer size!', error.message
    assert_equal "test", buffer.get_string
  end

  def test_advance_frozen_view
    buffer = IO::Buffer.for("test")
    buffer.freeze
    assert_raise(FrozenError) { buffer.advance(1) }
    assert_equal "test", buffer.get_string
  end

  #
  # invalidation
  #

  def test_resize_invalidates_views
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice(2, 4)

    buffer.resize(1)

    assert_equal 4, slice.size
    refute slice.valid?
    assert slice.null?
    assert_raise(IO::Buffer::InvalidatedError) { slice.get_string }
    assert_raise(IO::Buffer::InvalidatedError) { slice.advance(1) }
    assert_raise(IO::Buffer::InvalidatedError) { slice.each_byte { |x| } }
    assert_raise(IO::Buffer::InvalidatedError) { slice.locked { } }
    assert_includes header(slice), "NULL SLICE INVALID"
    # The header still prints, with no dump.
    assert_equal 1, slice.inspect.split("\n").size
  end

  def test_free_invalidates_views
    buffer = IO::Buffer.new(8)
    slice = buffer.slice(0, 4)
    buffer.free
    refute slice.valid?
    assert_raise(IO::Buffer::InvalidatedError) { slice.get_string }
  end

  def test_writes_visible_through_views
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice(2, 4)
    buffer.set_string("XY", 2)
    assert_equal "XYef", slice.get_string
  end

  #
  # locks
  #

  def test_locked
    buffer = IO::Buffer.new(128)

    buffer.locked do
      assert_predicate buffer, :locked?
      # Locking is counted: a nested locked {} does not raise.
      buffer.locked { assert_predicate buffer, :locked? }

      error = assert_raise(IO::Buffer::LockedError) { buffer.resize(256) }
      assert_equal 'Cannot resize locked buffer!', error.message
      error = assert_raise(IO::Buffer::LockedError) { buffer.free }
      assert_equal 'Buffer is locked!', error.message
      error = assert_raise(IO::Buffer::LockedError) { buffer.transfer }
      assert_equal 'Cannot transfer ownership of locked buffer!', error.message
    end

    refute_predicate buffer, :locked?
    assert_equal 128, buffer.size
  end

  def test_locked_view
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice

    buffer.locked do
      assert_predicate slice, :locked?
      slice.advance(1)
      assert_equal "bcdefgh", slice.get_string
    end
  end

  # A view follows its source; the storage's lock does not stop the view.
  def test_locked_view_resize
    buffer = IO::Buffer.new(8)
    slice = buffer.slice(0, 4)
    buffer.locked { slice.resize(2) }
    assert_equal 2, slice.size
  end

  #
  # reading and writing bytes
  #

  def test_get_string
    message = "Hello World 🤓"

    buffer = IO::Buffer.new(128)
    buffer.set_string(message)

    chunk = buffer.get_string(0, message.bytesize, Encoding::UTF_8)
    assert_equal message, chunk
    assert_equal Encoding::UTF_8, chunk.encoding

    chunk = buffer.get_string(0, message.bytesize, Encoding::BINARY)
    assert_equal Encoding::BINARY, chunk.encoding
  end

  def test_get_string_keeps_nuls
    buffer = IO::Buffer.new(4)
    buffer.set_string("\x00A\x00B", 0)
    assert_equal [0, 65, 0, 66], buffer.get_string.bytes
  end

  def test_get_string_errors
    buffer = IO::Buffer.new(128)

    error = assert_raise(ArgumentError) { buffer.get_string(0, 129) }
    assert_equal 'Specified offset+length is bigger than the buffer size!', error.message

    error = assert_raise(ArgumentError) { buffer.get_string(-1) }
    assert_equal "Offset can't be negative!", error.message
  end

  def test_zero_length_get_string
    buffer = IO::Buffer.new(64).slice(0, 0)
    assert_equal "", buffer.get_string

    buffer = IO::Buffer.new(0)
    assert_equal "", buffer.get_string
  end

  def test_set_string_strict_bounds
    buffer = IO::Buffer.new(8)
    error = assert_raise(ArgumentError) { buffer.set_string("hello world") }
    assert_equal 'Specified offset+length is bigger than the buffer size!', error.message
  end

  def test_set_string_source_offset
    buffer = IO::Buffer.new(8)
    assert_equal 3, buffer.set_string("hello", 0, 3, 2)
    assert_equal "llo", buffer.get_string(0, 3)
  end

  def test_clear
    buffer = IO::Buffer.new(8)
    buffer.clear(0xAA, 2, 3)
    assert_equal [0, 0, 0xAA, 0xAA, 0xAA, 0, 0, 0], buffer.get_string.bytes

    error = assert_raise(ArgumentError) { buffer.clear(1, 2, 7) }
    assert_equal 'Specified offset+length is bigger than the buffer size!', error.message
  end

  def test_copy
    source = IO::Buffer.new(8)
    source.clear(65, 0, 1)
    destination = IO::Buffer.new(8)
    destination.copy(source)
    assert_equal "A\x00\x00\x00\x00\x00\x00\x00", destination.get_string
  end

  def test_copy_offset_uses_full_source
    source = IO::Buffer.new(8)
    destination = IO::Buffer.new(8)
    # The default length is the source size, so an offset that does not fit
    # is refused rather than clamped.
    assert_raise(ArgumentError) { destination.copy(source, 3) }
  end

  def test_copy_with_source_offset
    source = IO::Buffer.for("hello")
    destination = IO::Buffer.new(8)
    assert_equal 3, destination.copy(source, 0, 3, 2)
    assert_equal "llo", destination.get_string(0, 3)
  end

  def test_copy_from_null_answers_zero
    source = IO::Buffer.new(8)
    source.free
    destination = IO::Buffer.new(8)
    assert_equal 0, destination.copy(source)
  end

  #
  # resize
  #

  def test_resize
    buffer = IO::Buffer.new

    buffer.resize(2048)
    assert_equal 2048, buffer.size

    buffer.resize(4096)
    assert_equal 4096, buffer.size
  end

  def test_resize_preserves_content
    message = "Hello World"
    buffer = IO::Buffer.new(1024)
    buffer.set_string(message)
    buffer.resize(2048)
    assert_equal message, buffer.get_string(0, message.bytesize)
  end

  def test_resize_returns_self
    buffer = IO::Buffer.new(8)
    assert_same buffer, buffer.resize(4)
    assert_equal 4, buffer.size
  end

  def test_resize_zero
    buffer = IO::Buffer.new(1)

    buffer.resize(0)
    assert_equal 0, buffer.size

    buffer.resize(1)
    assert_equal 1, buffer.size
  end

  def test_resize_after_free_allocates
    buffer = IO::Buffer.new(4)
    buffer.free
    buffer.resize(6)
    assert_equal 6, buffer.size
    assert buffer.valid?
    refute buffer.null?
  end

  def test_slice_resize_shrinks
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice(0, 6)
    assert_same slice, slice.resize(2)
    assert_equal 2, slice.size
    assert_equal 8, buffer.size
    assert_equal "ab", slice.get_string
  end

  def test_slice_resize_beyond_source
    buffer = IO::Buffer.new(8)
    slice = buffer.slice(2, 4)
    error = assert_raise(ArgumentError) { slice.resize(10) }
    assert_equal 'Resized slice exceeds its source buffer!', error.message
  end

  # The bound is the CURRENT extent of the source, not the extent at view
  # creation: after a shrink a view cannot grow past the new size. The view
  # stays invalidated (the resize itself is not a read).
  def test_slice_resize_after_source_shrank
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice(0, 4)
    buffer.resize(6)
    slice.resize(6)
    assert_equal 6, slice.size
    assert_equal "abcdef", slice.get_string
    error = assert_raise(ArgumentError) { slice.resize(7) }
    assert_equal 'Resized slice exceeds its source buffer!', error.message
  end

  def test_slice_resize_restores_validity
    # A view is only a range: the storage shrinking past it invalidates it,
    # and resizing it back into the storage makes it valid again.
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice(4, 4)
    buffer.resize(6)

    assert_equal false, slice.valid?
    assert_equal true, slice.null?
    assert_equal 4, slice.size
    assert_equal "#<IO::Buffer::Slice 0x0000000000000000+4 NULL SLICE INVALID>",
      slice.inspect.split("\n").first
    assert_raise(IO::Buffer::InvalidatedError) { slice.get_string }
    error = assert_raise(ArgumentError) { slice.resize(5) }
    assert_equal 'Resized slice exceeds its source buffer!', error.message

    slice.resize(2)
    assert_equal true, slice.valid?
    assert_equal "ef", slice.get_string
  end

  def test_slice_resize_validates_the_source_chain
    # Resizing asks the source whether IT is valid, so a view of an
    # invalidated view is refused with CRuby's shorter message.
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    outer = buffer.slice(2, 6)
    inner = outer.slice(2, 2)
    assert_equal "ef", inner.get_string

    buffer.resize(3)
    assert_equal false, inner.valid?
    error = assert_raise(IO::Buffer::InvalidatedError) { inner.resize(1) }
    assert_equal 'Buffer is invalid!', error.message
  end

  #
  # comparison and dup
  #

  def test_compare_same_size
    buffer1 = IO::Buffer.new(1)
    assert_equal buffer1, buffer1

    buffer2 = IO::Buffer.new(1)
    buffer1.set_value(:U8, 0, 0x10)
    buffer2.set_value(:U8, 0, 0x20)

    assert_negative buffer1 <=> buffer2
    assert_positive buffer2 <=> buffer1
  end

  def test_compare_different_size
    buffer1 = IO::Buffer.new(3)
    buffer2 = IO::Buffer.new(5)

    assert_negative buffer1 <=> buffer2
    assert_positive buffer2 <=> buffer1
  end

  def test_compare_zero_length
    buffer1 = IO::Buffer.new(0)
    buffer2 = IO::Buffer.new(1)

    assert_negative buffer1 <=> buffer2
    assert_positive buffer2 <=> buffer1
  end

  def test_dup_storage_is_deep
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    copy = buffer.dup
    refute_same buffer, copy
    buffer.set_string("XY", 0)
    assert_equal "ab", copy.get_string(0, 2)
    assert_equal "XY", buffer.get_string(0, 2)
  end

  def test_dup_external_owns_a_copy
    buffer = IO::Buffer.for("test")
    copy = buffer.dup
    # CRuby's copy of an external buffer is an ordinary internal storage.
    assert_equal IO::Buffer::Storage, copy.class
    assert_includes header(copy), "INTERNAL"
    copy.set_string("x", 0)
    assert_equal "xest", copy.get_string
    assert_equal "test", buffer.get_string
  end

  def test_dup_slice_shares_memory
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    slice = buffer.slice(1, 4)
    copy = slice.dup
    refute_same slice, copy
    assert_equal IO::Buffer::Slice, copy.class
    buffer.set_string("QQ", 1)
    assert_equal "QQde", copy.get_string
  end

  #
  # values and iteration
  #

  # Check that values round-trip.
  RANGES = {
    :U8 => [0, 2**8-1],
    :S8 => [-2**7, 0, 2**7-1],

    :U16 => [0, 2**16-1],
    :S16 => [-2**15, 0, 2**15-1],
    :u16 => [0, 2**16-1],
    :s16 => [-2**15, 0, 2**15-1],

    :U32 => [0, 2**32-1],
    :S32 => [-2**31, 0, 2**31-1],
    :u32 => [0, 2**32-1],
    :s32 => [-2**31, 0, 2**31-1],

    # :U64 => [0, 2**64-1],
    # :S64 => [-2**63, 0, 2**63-1],
    # :u64 => [0, 2**64-1],
    # :s64 => [-2**63, 0, 2**63-1],

    :F32 => [-1.0, 0.0, 0.5, 1.0, 128.0],
    :F64 => [-1.0, 0.0, 0.5, 1.0, 128.0],
  }

  def test_get_set_value
    buffer = IO::Buffer.new(128)

    RANGES.each do |data_type, values|
      values.each do |value|
        buffer.set_value(data_type, 0, value)
        assert_equal value, buffer.get_value(data_type, 0), "Converting #{value} as #{data_type}."
      end
    end
  end

  def test_get_value_beyond_end
    buffer = IO::Buffer.new(4)
    error = assert_raise(ArgumentError) { buffer.get_value(:U16, 3) }
    assert_equal 'Type extends beyond end of buffer! (offset=3 > size=4)', error.message
  end

  def test_get_set_values
    buffer = IO::Buffer.new(128)

    RANGES.each do |data_type, values|
      format = [data_type] * values.size

      buffer.set_values(format, 0, values)
      assert_equal values, buffer.get_values(format, 0), "Converting #{values} as #{format}."
    end
  end

  def test_zero_length_get_set_values
    buffer = IO::Buffer.new(0)

    assert_equal [], buffer.get_values([], 0)
    assert_equal 0, buffer.set_values([], 0, [])
  end

  def test_values
    buffer = IO::Buffer.new(128)

    RANGES.each do |data_type, values|
      format = [data_type] * values.size

      buffer.set_values(format, 0, values)
      assert_equal values, buffer.values(data_type, 0, values.size), "Reading #{values} as #{format}."
    end
  end

  def test_values_count_beyond_end
    buffer = IO::Buffer.new(8)
    error = assert_raise(ArgumentError) { buffer.values(:U8, 0, 9) }
    assert_equal 'Type extends beyond end of buffer! (offset=8 > size=8)', error.message
  end

  # each yields the pair (offset, value).
  def test_each
    buffer = IO::Buffer.new(128)

    RANGES.each do |data_type, values|
      format = [data_type] * values.size
      data_type_size = IO::Buffer.size_of(data_type)
      values_with_offsets = values.map.with_index{|value, index| [index * data_type_size, value]}

      buffer.set_values(format, 0, values)
      assert_equal values_with_offsets, buffer.each(data_type, 0, values.size).to_a, "Reading #{values} as #{data_type}."
    end
  end

  def test_each_offsets_are_absolute
    buffer = IO::Buffer.for("abcd")
    pairs = []
    buffer.each(:U8, 1, 2) { |offset, value| pairs << [offset, value] }
    assert_equal [[1, 98], [2, 99]], pairs
  end

  def test_each_without_block_returns_enumerator
    buffer = IO::Buffer.for("abc")
    assert_equal [[0, 97], [1, 98]], buffer.each(:U8).first(2)
    assert_equal [97, 98, 99], buffer.each_byte.to_a
  end

  def test_zero_length_each
    buffer = IO::Buffer.new(0)

    assert_equal [], buffer.each(:U8).to_a
  end

  def test_each_byte
    string = "The quick brown fox jumped over the lazy dog."
    buffer = IO::Buffer.for(string)

    assert_equal string.bytes, buffer.each_byte.to_a
    assert_equal [104, 101], buffer.each_byte(1, 2).to_a
  end

  def test_zero_length_each_byte
    buffer = IO::Buffer.new(0)

    assert_equal [], buffer.each_byte.to_a
  end

  #
  # hexdump, display, inspect
  #

  def test_hexdump
    buffer = IO::Buffer.for("Hello World")
    assert_equal "0x00000000  48 65 6c 6c 6f 20 57 6f 72 6c 64                Hello World", buffer.hexdump
    assert_equal "0x00000006  57 6f 72 6c 64                                  World", buffer.hexdump(6, 5)
    assert_equal "0x00000000  48 65 He\n0x00000002  6c 6c ll", buffer.hexdump(0, 4, 2)
  end

  def test_hexdump_rejects_small_width
    error = assert_raise(ArgumentError) { IO::Buffer.for("abc").hexdump(0, nil, 0) }
    assert_equal 'Width must be at least 1!', error.message
  end

  def test_hexdump_of_null_buffer_is_nil
    buffer = IO::Buffer.new(4)
    buffer.free
    assert_nil buffer.hexdump
    assert_equal 1, buffer.inspect.split("\n").size
  end

  def test_display
    buffer = IO::Buffer.new(4)
    buffer.set_string("ab", 0)
    io = StringIO.new
    assert_nil buffer.display(io)
    out = io.string
    assert out.start_with?("#<IO::Buffer::Storage 0x"), out
    assert_includes out, "+4 INTERNAL>"
    assert_includes out, "0x00000000  61 62 00 00                                     ab.."
  end

  def test_inspect
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    assert_includes header(buffer), "IO::Buffer::Storage"
    assert_includes header(buffer), "+8 INTERNAL"

    slice = buffer.slice(1, 4)
    assert_includes header(slice), "IO::Buffer::Slice"
    assert_includes header(slice), "+4 SLICE"
  end

  def test_bit_count
    assert_equal 4, IO::Buffer.for("\x03\x0c").bit_count
    assert_equal 3, IO::Buffer.for("abc").bit_count(0, 1)
    assert_equal 7, IO::Buffer.for("abc").bit_count(1)
    buffer = IO::Buffer.new(4)
    buffer.free
    assert_equal 0, buffer.bit_count
  end

  #
  # the IO methods: ONE operation, (buffer offset, length), count answer
  #

  def test_read
    hello_world_tempfile do |io|
      buffer = IO::Buffer.new(128)
      assert_equal 11, buffer.read(io)
      assert_equal "Hello World", buffer.get_string(0, 11)
    end
  end

  def test_read_with_buffer_offset
    hello_world_tempfile do |io|
      buffer = IO::Buffer.new(128)
      # The second positional is the BUFFER offset, not the length.
      assert_equal 11, buffer.read(io, 6)
      assert_equal "Hello World", buffer.get_string(6, 11)
    end
  end

  def test_read_with_length
    hello_world_tempfile do |io|
      buffer = IO::Buffer.new(128)
      assert_equal 5, buffer.read(io, 0, 5)
      assert_equal "Hello", buffer.get_string(0, 5)
      # The IO position advances: the next read continues after it.
      assert_equal 5, buffer.read(io, 0, 5)
      assert_equal " Worl", buffer.get_string(0, 5)
    end
  end

  def test_read_zero_length
    hello_world_tempfile do |io|
      buffer = IO::Buffer.new(128)
      assert_equal 0, buffer.read(io, 0, 0)
    end
  end

  def test_read_at_eof_answers_zero
    hello_world_tempfile do |io|
      buffer = IO::Buffer.new(128)
      assert_equal 11, buffer.read(io)
      assert_equal 0, buffer.read(io)
    end
  end

  def test_read_length_beyond_buffer
    hello_world_tempfile do |io|
      buffer = IO::Buffer.new(4)
      error = assert_raise(ArgumentError) { buffer.read(io, 0, 9) }
      assert_equal 'Specified offset+length is bigger than the buffer size!', error.message
    end
  end

  def test_write
    io = Tempfile.new

    buffer = IO::Buffer.new(5)
    buffer.set_string("Hello")
    # The default length is the whole buffer, not the written text.
    assert_equal 5, buffer.write(io)

    io.seek(0)
    assert_equal "Hello", io.read(5)
  ensure
    io.close!
  end

  def test_write_with_buffer_offset_and_length
    io = Tempfile.new

    buffer = IO::Buffer.new(5)
    buffer.set_string("Hello")
    # 4.1 order: (io, buffer offset, length)
    assert_equal 4, buffer.write(io, 1, 4)

    io.seek(0)
    assert_equal "ello", io.read(4)
  ensure
    io.close!
  end

  def test_write_zero_length
    io = Tempfile.new

    buffer = IO::Buffer.new(5)
    buffer.set_string("Hello")
    assert_equal 0, buffer.write(io, 0, 0)

    io.seek(0)
    assert_nil io.read(1)
  ensure
    io.close!
  end

  def test_pread
    io = Tempfile.new
    io.write("Hello World")
    io.seek(0)

    buffer = IO::Buffer.new(128)
    assert_equal 5, buffer.pread(io, 6, 0, 5)
    assert_equal "World", buffer.get_string(0, 5)
    assert_equal 0, io.tell
  ensure
    io.close!
  end

  def test_pread_with_buffer_offset
    io = Tempfile.new
    io.write("Hello World")
    io.seek(0)

    buffer = IO::Buffer.new(128)
    assert_equal 5, buffer.pread(io, 6, 2, 5)
    assert_equal "World", buffer.get_string(2, 5)
    assert_equal 0, io.tell
  ensure
    io.close!
  end

  def test_pwrite
    io = Tempfile.new

    buffer = IO::Buffer.new(128)
    buffer.set_string("World", 0)
    assert_equal 5, buffer.pwrite(io, 6, 0, 5)

    assert_equal 0, io.tell

    io.seek(6)
    assert_equal "World", io.read(5)
  ensure
    io.close!
  end

  def test_pwrite_with_buffer_offset
    io = Tempfile.new

    buffer = IO::Buffer.new(128)
    buffer.set_string("Hello World", 0)
    assert_equal 5, buffer.pwrite(io, 0, 6, 5)

    io.seek(0)
    assert_equal "World", io.read(5)
  ensure
    io.close!
  end

  def test_io_methods_reject_stringio
    buffer = IO::Buffer.new(4)
    error = assert_raise(TypeError) { buffer.read(StringIO.new("ab")) }
    assert_equal 'no implicit conversion of StringIO into IO', error.message
  end

  #
  # logical operators
  #

  def test_operators
    source = IO::Buffer.for("1234123412")
    mask = IO::Buffer.for("133\x00")

    assert_equal "123\x00123\x0012", (source & mask).get_string
    assert_equal "1334133413", (source | mask).get_string
    assert_equal "\x00\x01\x004\x00\x01\x004\x00\x01", (source ^ mask).get_string
    assert_equal "\xce\xcd\xcc\xcb\xce\xcd\xcc\xcb\xce\xcd", (~source).get_string
  end

  def test_operators_answer_storage
    source = IO::Buffer.for("1234")
    assert_equal IO::Buffer::Storage, (source & IO::Buffer.for("\xFF")).class
  end

  def test_inplace_operators
    source = IO::Buffer.for("1234123412")
    mask = IO::Buffer.for("133\x00")

    assert_equal "123\x00123\x0012", source.dup.and!(mask).get_string
    assert_equal "1334133413", source.dup.or!(mask).get_string
    assert_equal "\x00\x01\x004\x00\x01\x004\x00\x01", source.dup.xor!(mask).get_string
    assert_equal "\xce\xcd\xcc\xcb\xce\xcd\xcc\xcb\xce\xcd", source.dup.not!.get_string
  end

  def test_zero_length_mask_is_refused
    buffer = IO::Buffer.new(4)
    error = assert_raise(IO::Buffer::MaskError) { buffer & IO::Buffer.for("") }
    assert_equal 'Zero-length mask given!', error.message
  end

  def test_overlapping_mask_is_refused
    buffer = IO::Buffer.new(8)
    destination = buffer.slice(0, 4)
    mask = buffer.slice(2, 4)
    error = assert_raise(IO::Buffer::MaskError) { destination.and!(mask) }
    assert_equal 'Mask overlaps source buffer!', error.message
    assert_equal 8, buffer.size
  end

  def test_empty_destination_accepts_its_own_storage_as_mask
    buffer = IO::Buffer.new(8)
    buffer.set_string("abcdefgh", 0)
    [0, 4, 8].each do |offset|
      destination = buffer.slice(offset, 0)
      refute destination.null?
      assert_same destination, destination.and!(buffer)
      assert destination.empty?
      assert_equal "abcdefgh", buffer.get_string
    end
  end

  #
  # frozen buffers
  #

  def test_frozen_buffer_refuses_writes
    buffer = IO::Buffer.new(4)
    buffer.freeze
    error = assert_raise(FrozenError) { buffer.set_string("x", 0) }
    assert_includes error.message, "can't modify frozen IO::Buffer::Storage"
    assert_raise(FrozenError) { buffer.resize(8) }
  end
end
