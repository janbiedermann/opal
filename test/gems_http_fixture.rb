# frozen_string_literal: true

# The HTTP server the async gem minitests run against - the successor of
# spec/opal/gems/support/http_fixture.rb. That one needed a Node Worker of its
# own because Gem::HTTPTransport parked the event loop in Atomics.wait while a
# fetch ran; the async Net::HTTP::Client keeps the loop free, so the fixture is
# an in-process Net::HTTPServer here, on an ephemeral port.
#
# start(routes) answers a Promise of the server (its port comes back from
# #port / #base); stop closes it. A route value is either
#
#   body:    the response body (its bytes, one character per byte for BINARY)
#   type:    the content type, text/plain by default
#   etag:    an ETag; a request whose If-None-Match matches it answers 304
#   status:  the status to answer, 200 by default
#   headers: extra response headers
#
# or a callable answer(req, res) that finishes the response itself. The default
# routes are the ones the fetcher specs ask for: the bodies a spec builds
# itself - a compact index, a marshalled index, a .gem - travel in +routes+.
#
# The file answers the fixture server as it is called: it runs only on the
# minitest_cruby gem batch on node (a browser cannot listen).

require "base64"
require "corelib/array/pack"
require "io/buffer"
require "logger"
require "net/http/server"
require "promise/v2"
require "stringio"

module GemsHTTPFixture
  class << self
    def start(extra_routes = {})
      @routes = default_routes.merge(extra_routes)
      @server = Net::HTTPServer.new(host: "127.0.0.1", port: 0,
        logger: Logger.new(StringIO.new))
      @server.on_request {|req, res| handle(req, res) }

      ready = PromiseV2.allocate
      @server.start { ready.resolve }
      ready
    end

    def stop
      @server&.stop
      @server = nil
      nil
    end

    def port
      @server.listening_port
    end

    def base
      "http://127.0.0.1:#{port}"
    end

    private

    def default_routes
      bytes = [0x00, 0xff, 0xc3, 0xa9, 0x41].pack("C*")
      {
        "/info/rake" => { body: "rake,13.2.1\nrake,13.1.0\n" },
        "/bytes" => { body: bytes, type: "application/octet-stream" },
        "/redirect-once" => lambda {|_req, res| redirect(res, "/info/rake") },
        "/redirect-loop" => lambda {|_req, res| redirect(res, "/redirect-loop") },
        "/redirect-no-location" => lambda {|_req, res|
          res.status = 302
          res.finish
        },
        "/missing" => {
          status: 404, body: "not here",
          headers: { "x-error-message" => "no such gem" },
        },
        "/cond" => lambda {|req, res|
          if req.headers["if-modified-since"]
            res.status = 304
            res.finish
          else
            res["last-modified"] = "Wed, 01 Jan 2025 00:00:00 GMT"
            write_body(req, res, "fresh")
            res.finish
          end
        },
        "/auth" => lambda {|req, res|
          wanted = "Basic #{Base64.strict_encode64('usr:p/ss')}"
          if req.headers["authorization"] == wanted
            res.write "authorized"
            res.finish
          else
            res.status = 401
            res["www-authenticate"] = "Basic"
            write_body(req, res, "denied")
            res.finish
          end
        },
        "/echo" => lambda {|req, res|
          lines = [req.request_method]
          req.headers.each {|name, value| lines << "#{name}=#{value}" }
          write_body(req, res, lines.join("\n"))
          res.finish
        },
      }
    end

    def handle(req, res)
      route = @routes[req.path]

      if route.nil?
        res.status = 404
        res["x-error-message"] = "no such route"
        write_body(req, res, "not here")
        res.finish
        return
      end

      return route.call(req, res) if route.respond_to?(:call)

      if route[:etag] && req.headers["if-none-match"] == route[:etag]
        res.status = 304
        res.finish
        return
      end

      res.status = route[:status] || 200
      res["content-type"] = route[:type] || "text/plain"
      res["etag"] = route[:etag] if route[:etag]
      (route[:headers] || {}).each {|name, value| res[name] = value }
      write_body(req, res, route[:body].to_s)
      res.finish
    end

    def redirect(res, location)
      res.status = 302
      res["location"] = location
      res.finish
    end

    # A BINARY body is written as its bytes: the IO::Buffer keeps one byte per
    # character through the seam, where a string write would UTF-8 encode the
    # characters at 0x80 and above. A HEAD answer carries no body.
    def write_body(req, res, body)
      return if req.request_method == "HEAD"
      res.write IO::Buffer.for(body)
    end
  end
end
