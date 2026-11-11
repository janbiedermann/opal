# Tempfile: a real File at a unique path, the IO interface delegated
# to it - the CRuby shape (Tempfile < DelegateClass(File)), ported
# from the tempfile library (gem 0.3.1, the Ruby implementation the
# 3.4 series shipped).
#
# Opal adaptations: CRuby's ObjectSpace finalizer is replaced by the
# Reaper's at_exit sweep (Opal has no finalizers), and the perm is
# passed positionally to File.open because this corelib reads perm
# from the positional parameter, not the options hash.
require 'delegate'
require 'tmpdir'

class Tempfile < DelegateClass(File)
  # Tracks the files not yet unlinked; one at_exit per process removes
  # whatever their owners forgot (CRuby does this with an object
  # space finalizer, which opal has no equivalent of).
  class Reaper # :nodoc:
    @files   = {}
    @installed = false

    class << self
      def register(tempfile)
        @files[tempfile] = tempfile.path
        install
      end

      def installed?
        @installed
      end

      def install
        return if @installed
        @installed = true
        at_exit { clean }
      end

      def clean
        @files.each_value do |path|
          begin
            File.delete(path) if path && File.exist?(path)
          rescue StandardError
            nil
          end
        end
        @files = {}
      end
    end
  end

  # Tempfile.new(basename, tmpdir = nil, mode: 0, **options) - with a
  # block, yields the file and returns it (CRuby only warns there;
  # opal's rack uses have leaned on the yield).
  def self.new(*args, **opts, &block)
    file = super
    yield file if block
    file
  end

  def initialize(basename = '', tmpdir = nil, mode: 0, **options)
    @unlinked = false
    @mode = mode | File::RDWR | File::CREAT | File::EXCL
    tmpfile = nil
    ::Dir::Tmpname.create(basename, tmpdir, **options) do |tmpname, n, opts, _origdir|
      tmpfile = ::File.open(tmpname, @mode, 0o600, **opts)
      @opts = opts.dup.freeze
    end

    super(tmpfile)
    Tempfile::Reaper.register(self)
  end

  # Opens or reopens the file with mode "r+".
  def open
    _close

    mode = @mode & ~(File::CREAT | File::EXCL)
    __setobj__(::File.open(__getobj__.path, mode, 0o600, **@opts))

    __getobj__
  end

  def _close # :nodoc:
    __getobj__.close
  end
  protected :_close

  # Closes the file; an unlink_now true also unlinks (deletes) it.
  def close(unlink_now = false)
    _close
    unlink if unlink_now
  end

  # Closes and unlinks (deletes) the file, as close(true) does.
  def close!
    close(true)
  end

  # Unlinks (deletes) the file from the filesystem; the later close or
  # finalizer sweep then finds nothing to remove.
  def unlink
    return if @unlinked
    begin
      ::File.unlink(__getobj__.path)
    rescue Errno::ENOENT
    rescue Errno::EACCES
      # may not be able to unlink on Windows; just ignore
      return
    end

    @unlinked = true
  end
  alias delete unlink

  # The path of the temporary file, nil once #unlink has run.
  def path
    @unlinked ? nil : __getobj__.path
  end

  # The size of the temporary file (the writes reach the fd without
  # buffering here, so its stat answers live; a closed one reads the
  # disk).
  def size
    if !__getobj__.closed?
      __getobj__.size
    else
      ::File.size(__getobj__.path)
    end
  end
  alias length size

  def inspect
    if __getobj__.closed?
      "#<#{self.class}:#{path} (closed)>"
    else
      "#<#{self.class}:#{path}>"
    end
  end

  # Kernel's output methods are public on Object in opal, so they sit
  # in Delegator.public_api and DelegateClass(File) leaves them out of
  # the delegation; CRuby's Tempfile gets File's versions through
  # them, and the library specs use them.
  %i[print puts printf readline readlines gets putc].each do |mid|
    define_method(mid) { |*args| __getobj__.public_send(mid, *args) }
  end

  class << self
    # new plus a block that closes (but does not unlink) the file.
    def open(*args, **kw)
      tempfile = new(*args, **kw)

      if block_given?
        begin
          yield(tempfile)
        ensure
          tempfile.close
        end
      else
        tempfile
      end
    end

    # create returns a plain File; with a block the file is closed
    # and unlinked at the end, and anonymous: true unlinks it up
    # front (the fd stays usable, the path reads the bare tmpdir).
    def create(basename = '', tmpdir = nil, mode: 0, anonymous: false, **options, &block)
      if anonymous
        send :create_anonymous, basename, tmpdir, mode: mode, **options, &block
      else
        send :create_with_filename, basename, tmpdir, mode: mode, **options, &block
      end
    end

    private def create_with_filename(basename = '', tmpdir = nil, mode: 0, **options)
      tmpfile = nil
      ::Dir::Tmpname.create(basename, tmpdir, **options) do |tmpname, n, opts, _origdir|
        mode |= File::RDWR | File::CREAT | File::EXCL
        tmpfile = ::File.open(tmpname, mode, 0o600, **opts)
      end
      if block_given?
        begin
          yield tmpfile
        ensure
          unlinked = nil
          unless tmpfile.closed?
            if ::File.identical?(tmpfile, tmpfile.path)
              unlinked = ::File.unlink(tmpfile.path) rescue nil
            end
            tmpfile.close
          end
          unless unlinked
            begin
              ::File.unlink(tmpfile.path)
            rescue Errno::ENOENT
            end
          end
        end
      else
        tmpfile
      end
    end

    private def create_anonymous(basename = '', tmpdir = nil, mode: 0, **options, &block)
      tmpfile = nil
      tmpdir = ::Dir.tmpdir if tmpdir.nil?
      if defined?(::File::TMPFILE) # O_TMPFILE since Linux 3.11
        begin
          tmpfile = ::File.open(tmpdir, ::File::RDWR | ::File::TMPFILE, 0o600)
        rescue Errno::EISDIR, Errno::ENOENT, Errno::EOPNOTSUPP
          # kernel or the filesystem does not support O_TMPFILE
          # fallback to create-and-unlink
        end
      end
      if tmpfile.nil?
        mode |= ::File::SHARE_DELETE | ::File::BINARY
        tmpfile = send(:create_with_filename, basename, tmpdir, mode: mode, **options)
        ::File.unlink(tmpfile.path)
        tmppath = tmpfile.path
      end
      path = ::File.join(tmpdir, '')
      unless tmppath == path
        # clear the path: the fd rewrapped under the bare tmpdir name
        tmpfile.autoclose = false
        tmpfile = ::File.new(tmpfile.fileno, mode: ::File::RDWR, path: path)
      end
      if block
        begin
          yield tmpfile
        ensure
          tmpfile.close
        end
      else
        tmpfile
      end
    end
  end
end
