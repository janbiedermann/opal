# backtick_javascript: true
# use_strict: true

module ::Errno
  errors = [
    [:EPERM, 'Operation not permitted', 1],
    [:ENOENT, 'No such file or directory', 2],
    [:ESRCH, 'No such process', 3],
    [:ENXIO, 'No such device or address', 6],
    [:EBADF, 'Bad file descriptor', 9],
    [:ECHILD, 'No child processes', 10],
    [:EAGAIN, 'Try again', 11],
    # CRuby dedups Errno classes by their number: EWOULDBLOCK and EAGAIN are
    # ONE class object where the platform gives them one errno (the
    # "is the same class as ... if they represent the same errno value"
    # specs probe exactly this). The loop below keeps a number -> class memo.
    [:EWOULDBLOCK, 'The requested operation would block', 11],
    [:EACCES, 'Permission denied', 13],
    [:EBUSY, 'resource busy or locked', 16],
    [:EEXIST, 'File exists', 17],
    [:EXDEV, 'Cross-device link', 18],
    [:ENOTDIR, 'Not a directory', 20],
    [:EISDIR, 'Is a directory', 21],
    [:EINVAL, 'Invalid argument', 22],
    [:EMFILE, 'Too many open files', 24],
    [:ENOTTY, 'Not a tty', 25],
    [:ENOSPC, 'No space left on device', 28],
    [:ESPIPE, 'Illegal seek', 29],
    [:EROFS, 'Read-only file system', 30],
    [:EPIPE, 'Broken pipe', 32],
    [:ENAMETOOLONG, 'File name too long', 36],
    [:ENOTEMPTY, 'Directory not empty', 39],
    [:ELOOP, 'Too many symbolic links encountered', 40],
    [:EPROTO, 'Protocol error', 71],
    [:EFTYPE, 'Inappropriate file type or format', 79],
    [:EILSEQ, 'Illegal byte sequence', 84],
    [:EOPNOTSUPP, 'Operation not supported on transport endpoint', 95],
    # CRuby defines ENOTSUP alongside EOPNOTSUPP, both code 95 on Linux.
    [:ENOTSUP, 'Operation not supported', 95]
  ]

  klass = nil

  %x{
    var i;
    // (one class per errno NUMBER: a repeated number reuses the class built
    // for the first name - CRuby's rb_loaderror-style uclass sharing - and
    // the second name only becomes another constant for that same class)
    var by_errno = {};
    for (i = 0; i < errors.length; i++) {
      (function() { // Create a closure
        var class_name = errors[i][0];
        var default_message = errors[i][1];
        var errno = errors[i][2];

        if (by_errno[errno]) {
          klass = by_errno[errno];
          Opal.const_set(self, class_name, klass);
          return;
        }
        klass = Opal.klass(self, Opal.SystemCallError, class_name);
        klass.errno = errno;
        by_errno[errno] = klass;

        #{
          class << klass
            def new(name = nil)
              message = `default_message`
              message += " - #{name}" if name
              super(message)
            end
          end
        }
      })();
    }
  }
end

class ::SystemCallError < ::StandardError
  def errno
    self.class.errno
  end

  class << self
    attr_reader :errno
  end
end
