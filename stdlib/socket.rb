# backtick_javascript: true
# helpers: raise

# Minimal Socket layer over the Node.js `net` module. This is NOT the
# library/socket API port: Socket.new, UNIXSocket.connect, socketpair,
# getaddrinfo, sockaddr packing and the option API are missing (their
# node counterparts bind asynchronously, which the sync socket model
# here cannot join). It exists because the File.socket?/File.ftype/
# FileTest.socket? specs and the SocketSpecs.socket_path fixture only
# need a synchronously-bound unix socket: Node's Server.listen(path)
# runs uv_pipe_bind inline, so the socket file is visible to File.stat
# the moment listen returns.

class ::BasicSocket
  def close
    `if (self.$$socket_handle != null) { self.$$socket_handle.close(); self.$$socket_handle = null }`
    nil
  end

  def closed?
    `self.$$socket_handle === null`
  end
end

class ::Socket < ::BasicSocket
  AF_UNSPEC = 0
  AF_UNIX = 1
  AF_INET = 2
  AF_INET6 = 30 # the Linux/macOS value; FreeBSD answers 28 (model gap)

  PF_UNSPEC = AF_UNSPEC
  PF_UNIX = AF_UNIX
  PF_INET = AF_INET
  PF_INET6 = AF_INET6

  SOCK_STREAM = 1
  SOCK_DGRAM = 2
  SOCK_RAW = 3

  SHUT_RD = 0
  SHUT_WR = 1
  SHUT_RDWR = 2

  IPPROTO_IP = 0
  IPPROTO_TCP = 6
  IPPROTO_UDP = 17
end

class ::UNIXServer < ::Socket
  def initialize(path)
    %x{
      var path_str = String(#{path});
      if (path_str.length === 0) {
        $raise(Opal.ArgumentError, "empty pathname");
      }
      var server = require('node:net').createServer();
      // node reports bind failures (EADDRINUSE) through an async 'error'
      // event, which the synchronous listen model cannot join: let it
      // surface unhandled rather than answer a half-made server.
      server.on('error', function (err) { throw err; });
      server.listen(path_str);
      self.$$socket_handle = server;
      self.$$socket_path = path_str;
    }
  end

  def path
    `self.$$socket_path`
  end

  def addr
    `["AF_UNIX", self.$$socket_path]`
  end
end
