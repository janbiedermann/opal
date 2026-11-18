# backtick_javascript: true
# use_strict: true
# helpers: raise

module ::Errno
  # The system Errno set CRuby 4.0.9 defines on this Linux box, mirroring
  # its name -> number -> message table exactly (including the BSD/Mach
  # names that answer errno 0 here, and the EDEADLOCK/EWOULDBLOCK-style
  # aliases: one class per NUMBER, the first name defines the class, the
  # rest are constants for it - the one-per-number rule the shared
  # EAGAIN/EWOULDBLOCK specs pin). The specs derive their "unknown error
  # number" from Errno.constants.size, so a matching constant set is what
  # makes that arithmetic land on a real gap.
  errors = [
    [:NOERROR, 'Success', 0],
    [:EAUTH, 'Success', 0],
    [:EBADARCH, 'Success', 0],
    [:EBADEXEC, 'Success', 0],
    [:EBADMACHO, 'Success', 0],
    [:EBADRPC, 'Success', 0],
    [:ECAPMODE, 'Success', 0],
    [:EDEVERR, 'Success', 0],
    [:EDOOFUS, 'Success', 0],
    [:EFTYPE, 'Success', 0],
    [:EIPSEC, 'Success', 0],
    [:ELAST, 'Success', 0],
    [:ENEEDAUTH, 'Success', 0],
    [:ENOATTR, 'Success', 0],
    [:ENOPOLICY, 'Success', 0],
    [:ENOTCAPABLE, 'Success', 0],
    [:EPROCLIM, 'Success', 0],
    [:EPROCUNAVAIL, 'Success', 0],
    [:EPROGMISMATCH, 'Success', 0],
    [:EPROGUNAVAIL, 'Success', 0],
    [:EPWROFF, 'Success', 0],
    [:EQFULL, 'Success', 0],
    [:ERPCMISMATCH, 'Success', 0],
    [:ESHLIBVERS, 'Success', 0],
    [:EPERM, 'Operation not permitted', 1],
    [:ENOENT, 'No such file or directory', 2],
    [:ESRCH, 'No such process', 3],
    [:EINTR, 'Interrupted system call', 4],
    [:EIO, 'Input/output error', 5],
    [:ENXIO, 'No such device or address', 6],
    [:E2BIG, 'Argument list too long', 7],
    [:ENOEXEC, 'Exec format error', 8],
    [:EBADF, 'Bad file descriptor', 9],
    [:ECHILD, 'No child processes', 10],
    [:EAGAIN, 'Resource temporarily unavailable', 11],
    [:EWOULDBLOCK, 'Resource temporarily unavailable', 11],
    [:ENOMEM, 'Cannot allocate memory', 12],
    [:EACCES, 'Permission denied', 13],
    [:EFAULT, 'Bad address', 14],
    [:ENOTBLK, 'Block device required', 15],
    [:EBUSY, 'Device or resource busy', 16],
    [:EEXIST, 'File exists', 17],
    [:EXDEV, 'Invalid cross-device link', 18],
    [:ENODEV, 'No such device', 19],
    [:ENOTDIR, 'Not a directory', 20],
    [:EISDIR, 'Is a directory', 21],
    [:EINVAL, 'Invalid argument', 22],
    [:ENFILE, 'Too many open files in system', 23],
    [:EMFILE, 'Too many open files', 24],
    [:ENOTTY, 'Inappropriate ioctl for device', 25],
    [:ETXTBSY, 'Text file busy', 26],
    [:EFBIG, 'File too large', 27],
    [:ENOSPC, 'No space left on device', 28],
    [:ESPIPE, 'Illegal seek', 29],
    [:EROFS, 'Read-only file system', 30],
    [:EMLINK, 'Too many links', 31],
    [:EPIPE, 'Broken pipe', 32],
    [:EDOM, 'Numerical argument out of domain', 33],
    [:ERANGE, 'Numerical result out of range', 34],
    [:EDEADLK, 'Resource deadlock avoided', 35],
    [:EDEADLOCK, 'Resource deadlock avoided', 35],
    [:ENAMETOOLONG, 'File name too long', 36],
    [:ENOLCK, 'No locks available', 37],
    [:ENOSYS, 'Function not implemented', 38],
    [:ENOTEMPTY, 'Directory not empty', 39],
    [:ELOOP, 'Too many levels of symbolic links', 40],
    [:ENOMSG, 'No message of desired type', 42],
    [:EIDRM, 'Identifier removed', 43],
    [:ECHRNG, 'Channel number out of range', 44],
    [:EL2NSYNC, 'Level 2 not synchronized', 45],
    [:EL3HLT, 'Level 3 halted', 46],
    [:EL3RST, 'Level 3 reset', 47],
    [:ELNRNG, 'Link number out of range', 48],
    [:EUNATCH, 'Protocol driver not attached', 49],
    [:ENOCSI, 'No CSI structure available', 50],
    [:EL2HLT, 'Level 2 halted', 51],
    [:EBADE, 'Invalid exchange', 52],
    [:EBADR, 'Invalid request descriptor', 53],
    [:EXFULL, 'Exchange full', 54],
    [:ENOANO, 'No anode', 55],
    [:EBADRQC, 'Invalid request code', 56],
    [:EBADSLT, 'Invalid slot', 57],
    [:EBFONT, 'Bad font file format', 59],
    [:ENOSTR, 'Device not a stream', 60],
    [:ENODATA, 'No data available', 61],
    [:ETIME, 'Timer expired', 62],
    [:ENOSR, 'Out of streams resources', 63],
    [:ENONET, 'Machine is not on the network', 64],
    [:ENOPKG, 'Package not installed', 65],
    [:EREMOTE, 'Object is remote', 66],
    [:ENOLINK, 'Link has been severed', 67],
    [:EADV, 'Advertise error', 68],
    [:ESRMNT, 'Srmount error', 69],
    [:ECOMM, 'Communication error on send', 70],
    [:EPROTO, 'Protocol error', 71],
    [:EMULTIHOP, 'Multihop attempted', 72],
    [:EDOTDOT, 'RFS specific error', 73],
    [:EBADMSG, 'Bad message', 74],
    [:EOVERFLOW, 'Value too large for defined data type', 75],
    [:ENOTUNIQ, 'Name not unique on network', 76],
    [:EBADFD, 'File descriptor in bad state', 77],
    [:EREMCHG, 'Remote address changed', 78],
    [:ELIBACC, 'Can not access a needed shared library', 79],
    [:ELIBBAD, 'Accessing a corrupted shared library', 80],
    [:ELIBSCN, '.lib section in a.out corrupted', 81],
    [:ELIBMAX, 'Attempting to link in too many shared libraries', 82],
    [:ELIBEXEC, 'Cannot exec a shared library directly', 83],
    [:EILSEQ, 'Invalid or incomplete multibyte or wide character', 84],
    [:ERESTART, 'Interrupted system call should be restarted', 85],
    [:ESTRPIPE, 'Streams pipe error', 86],
    [:EUSERS, 'Too many users', 87],
    [:ENOTSOCK, 'Socket operation on non-socket', 88],
    [:EDESTADDRREQ, 'Destination address required', 89],
    [:EMSGSIZE, 'Message too long', 90],
    [:EPROTOTYPE, 'Protocol wrong type for socket', 91],
    [:ENOPROTOOPT, 'Protocol not available', 92],
    [:EPROTONOSUPPORT, 'Protocol not supported', 93],
    [:ESOCKTNOSUPPORT, 'Socket type not supported', 94],
    [:ENOTSUP, 'Operation not supported', 95],
    [:EOPNOTSUPP, 'Operation not supported', 95],
    [:EPFNOSUPPORT, 'Protocol family not supported', 96],
    [:EAFNOSUPPORT, 'Address family not supported by protocol', 97],
    [:EADDRINUSE, 'Address already in use', 98],
    [:EADDRNOTAVAIL, 'Cannot assign requested address', 99],
    [:ENETDOWN, 'Network is down', 100],
    [:ENETUNREACH, 'Network is unreachable', 101],
    [:ENETRESET, 'Network dropped connection on reset', 102],
    [:ECONNABORTED, 'Software caused connection abort', 103],
    [:ECONNRESET, 'Connection reset by peer', 104],
    [:ENOBUFS, 'No buffer space available', 105],
    [:EISCONN, 'Transport endpoint is already connected', 106],
    [:ENOTCONN, 'Transport endpoint is not connected', 107],
    [:ESHUTDOWN, 'Cannot send after transport endpoint shutdown', 108],
    [:ETOOMANYREFS, 'Too many references: cannot splice', 109],
    [:ETIMEDOUT, 'Connection timed out', 110],
    [:ECONNREFUSED, 'Connection refused', 111],
    [:EHOSTDOWN, 'Host is down', 112],
    [:EHOSTUNREACH, 'No route to host', 113],
    [:EALREADY, 'Operation already in progress', 114],
    [:EINPROGRESS, 'Operation now in progress', 115],
    [:ESTALE, 'Stale file handle', 116],
    [:EUCLEAN, 'Structure needs cleaning', 117],
    [:ENOTNAM, 'Not a XENIX named type file', 118],
    [:ENAVAIL, 'No XENIX semaphores available', 119],
    [:EISNAM, 'Is a named type file', 120],
    [:EREMOTEIO, 'Remote I/O error', 121],
    [:EDQUOT, 'Disk quota exceeded', 122],
    [:ENOMEDIUM, 'No medium found', 123],
    [:EMEDIUMTYPE, 'Wrong medium type', 124],
    [:ECANCELED, 'Operation canceled', 125],
    [:ENOKEY, 'Required key not available', 126],
    [:EKEYEXPIRED, 'Key has expired', 127],
    [:EKEYREVOKED, 'Key has been revoked', 128],
    [:EKEYREJECTED, 'Key was rejected by service', 129],
    [:EOWNERDEAD, 'Owner died', 130],
    [:ENOTRECOVERABLE, 'State not recoverable', 131],
    [:ERFKILL, 'Operation not possible due to RF-kill', 132],
    [:EHWPOISON, 'Memory page has hardware error', 133]
  ]

  klass = nil

  %x{
    var i;
    // (one class per errno NUMBER: a repeated number reuses the class built
    // for the first name - CRuby's rb_loaderror-style uclass sharing - and
    // the second name only becomes another constant for that same class)
    var by_errno = {};
    // (the lookup tables SystemCallError's constructor reads: the Errno
    // class for a known number and that number's strerror string)
    Opal.errno_classes = by_errno;
    var msgs = Opal.errno_msgs = {};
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
        // (CRuby keeps the number on each class as the Errno constant -
        // Errno::EINVAL::Errno == 2 - and the specs read it)
        Opal.const_set(klass, "Errno", errno);
        by_errno[errno] = klass;
        msgs[errno] = default_message;
      })();
    }
  }
end

class ::SystemCallError < ::StandardError
  %x{
    // CRuby composes the message in the constructor and redirects .new to
    // the Errno class the errno names: "<strerror> - <mesg>", or with a
    // location "<strerror> @ <loc> - <mesg>"; an unknown number answers
    // "Unknown error N - <mesg>", and an explicit nil errno "unknown
    // error". On an Errno class the errno is the class's own, and the
    // second argument is the location, not the errno.
    // (class-level Errno numbers are plain JS properties on the class
    // object, and Opal class objects do NOT inherit those through a JS
    // prototype - only methods ride the $$super chain - so a subclass of
    // an Errno class finds its number (and its default message) here)
    function $sce_class_errno(klass) {
      while (klass && klass !== Opal.Object && klass.$$is_class) {
        var e = klass.errno;
        if (typeof e === "number" || typeof e === "bigint") return e;
        klass = klass.$$super;
      }
      return undefined;
    }

    function $sce_is_num(v) {
      return typeof v === "number" || typeof v === "bigint";
    }

    // NUM2INT-shaped: Floats truncate toward zero, a zero-imagined
    // Complex reduces to its real part, anything else that lacks
    // #to_int is a TypeError and a Complex that cannot reduce is the
    // RangeError CRuby gives.
    function $sce_int(v) {
      if (v === undefined || v === nil) return nil;
      if (typeof v === "number") return Math.trunc(v);
      if (typeof v === "bigint") return Number(v);
      if (v.$$class === Opal.Complex) {
        if (v.imag !== 0)
          $raise(Opal.RangeError, "can't convert " + v.$to_s() + " into Integer");
        return Math.trunc(v.real);
      }
      if (v["$to_int"] && !v["$to_int"].$$stub) {
        var t = v.$to_int();
        if (typeof t === "number") return Math.trunc(t);
        if (typeof t === "bigint") return Number(t);
        $raise(Opal.TypeError, "can't convert " + $sce_klass_name(v) +
          " into Integer (" + $sce_klass_name(v) + "#to_int gives " +
          $sce_klass_name(t) + ")");
      }
      $raise(Opal.TypeError, "no implicit conversion of " +
        $sce_klass_name(v) + " into Integer");
    }

    function $sce_mesg(v) {
      if (v === undefined || v === nil) return nil;
      if (typeof v === "string" || v.$$is_string) return v;
      // (the $$stub guard: primitives answer stub functions on the
      // prototype for methods they do not have, and calling one raises
      // a NoMethodError instead of falling to the TypeError below)
      if (v["$to_str"] && !v["$to_str"].$$stub) {
        var s = v.$to_str();
        if (s !== nil && s !== undefined && (typeof s === "string" || s.$$is_string))
          return s;
      }
      $raise(Opal.TypeError, "no implicit conversion of " +
        $sce_klass_name(v) + " into String");
    }

    // the location goes through to_str where it answers one and #to_s
    // otherwise (SystemCallError.new("m", 2, 5) reads "@ 5")
    function $sce_loc(v) {
      if (v === undefined || v === nil) return nil;
      if (typeof v === "string" || v.$$is_string) return v;
      if (v["$to_str"] && !v["$to_str"].$$stub) {
        var s = v.$to_str();
        if (s !== nil && s !== undefined && (typeof s === "string" || s.$$is_string))
          return s;
      }
      if (typeof v !== "object" && typeof v !== "function") return String(v);
      var t = v.$to_s();
      if (typeof t === "string" || t.$$is_string) return t;
      return String(t);
    }

    // TypeError messages name the class; Opal primitives (numbers,
    // booleans) answer no #class from a raw JS site
    function $sce_klass_name(v) {
      if (typeof v === "number" || typeof v === "bigint") return "Integer";
      if (typeof v === "boolean") return v ? "TrueClass" : "FalseClass";
      if (typeof v === "string") return "String";
      return v.$$class ? v.$$class.$to_s() : typeof v;
    }

    function $sce_compose(base, mesg, loc) {
      if (loc !== nil && loc !== undefined) base = base + " @ " + loc;
      if (mesg !== nil && mesg !== undefined) base = base + " - " + mesg;
      return base;
    }

    // the composed message for one parsed (mesg, errno?, loc?) shape;
    // klass_errno is the class's own errno (an Errno class) or undefined
    function $sce_init(self, args) {
      var argc = args.length;
      var klass_errno = $sce_class_errno(self.$$class);
      var mesg = nil, loc = nil, base;

      if (klass_errno !== undefined) {
        // an Errno class instance: (mesg?, loc?) - the errno is the class's
        if (argc > 2)
          $raise(Opal.ArgumentError,
            "wrong number of arguments (given " + argc + ", expected 0..2)");
        mesg = $sce_mesg(args[0]);
        if (argc > 1) loc = $sce_loc(args[1]);
        base = Opal.errno_msgs[klass_errno];
        self.message = $sce_compose(base, mesg, loc);
        return;
      }

      if (argc === 0 || argc > 3)
        $raise(Opal.ArgumentError,
          "wrong number of arguments (given " + argc + ", expected 1..3)");
      // (eno_set tracks whether an errno argument came in - the @errno
      // slot is proto-declared to nil, so reading it back cannot tell
      // absent from an explicit nil)
      var eno_set = false, eno = nil;
      if (argc === 1 && $sce_is_num(args[0])) {
        // a lone Integer is the errno, not the message
        eno = $sce_int(args[0]); eno_set = true; self.errno = eno;
        mesg = nil;
      }
      else {
        mesg = $sce_mesg(args[0]);
        if (argc >= 2) { eno = $sce_int(args[1]); eno_set = true; self.errno = eno; }
        if (argc === 3) loc = $sce_loc(args[2]);
      }
      if (eno_set) {
        base = eno === nil ? "unknown error" :
          (Opal.errno_msgs[eno] !== undefined ?
            Opal.errno_msgs[eno] : "Unknown error " + eno);
        self.message = $sce_compose(base, mesg, loc);
      }
      else {
        self.message = (mesg === nil) ? "unknown error" : mesg;
      }
    }

    function $sce_build(klass, args) {
      var argc = args.length, n = nil, klass2 = klass;
      if (klass === Opal.SystemCallError) {
        if (argc === 0 || argc > 3)
          $raise(Opal.ArgumentError,
            "wrong number of arguments (given " + argc + ", expected 1..3)");
        // (the errno argument picks the CLASS before construction - CRuby's
        // sce_new; on an Errno class the second argument is the location)
        if (argc === 1 && $sce_is_num(args[0])) n = $sce_int(args[0]);
        else if (argc >= 2) n = $sce_int(args[1]);
        if (n !== nil && Opal.errno_classes[n]) klass2 = Opal.errno_classes[n];
        if (klass2 !== klass) {
          // redirect: the raw (mesg, errno) pair would read the errno as a
          // location on the Errno class, so hand it the parsed (mesg, loc)
          var mesg = (argc === 1 && $sce_is_num(args[0])) ? nil : $sce_mesg(args[0]);
          var loc = argc === 3 ? $sce_loc(args[2]) : nil;
          var obj = klass2["$allocate"]();
          // (through $initialize, so a subclass's own initialize - the
          // "can be subclassed" spec - still runs)
          obj["$initialize"](mesg, loc);
          return obj;
        }
      }
      var obj2 = klass2["$allocate"]();
      obj2["$initialize"].apply(obj2, args);
      return obj2;
    }
  }

  class << self
    # call-seq:
    #   SystemCallError.new(string, int = Errno)
    #   SystemCallError.new(int)
    #   Errno::X.new(string, loc = nil)
    def new(*args)
      `$sce_build(self, args)`
    end

    attr_reader :errno
  end

  # @private
  def initialize(*args)
    `$sce_init(self, args)`
    nil
  end

  def errno
    # (an explicit nil errno stores nil and answers nil; an Errno class
    # instance answers its class's number through the singleton chain)
    e = @errno
    return e unless e.nil?
    `$sce_class_errno(self.$$class) === undefined ? nil : $sce_class_errno(self.$$class)`
  end
end
