# backtick_javascript: true
# frozen_string_literal: true

require "base64"

# The request verbs and the response classes of the Opal HTTP client: the
# verbs a program hands to Net::HTTP::Client#request and the Net::HTTPXxx
# family every request answers, with the shape the gem port reads a response
# through - `case response when Net::HTTPNotModified`, response["Location"],
# response.body, response.class.body_permitted?. The status classes are
# siblings of Net::HTTP and the verbs are nested in it, as upstream net-http
# has them.
#
# Part of require "net/http" (see net/http.rb); the async client itself is
# net/http/client.rb.

module Net
  ##
  # The response: code, message, headers, body. The hierarchy and the
  # per-class body_permitted? are Net::HTTP's, and so are the names.

  class HTTPResponse
    class << self
      def body_permitted?
        true
      end
    end

    attr_accessor :uri
    attr_reader :code, :message, :headers

    def initialize(code, message, headers, body)
      @code = code.to_s
      @message = message.to_s
      # Net::HTTP keeps its response header names lower case and reads them
      # that way whatever case they were given in; the transport hands this
      # class the names fetch had already lower-cased, but a response built
      # by hand - a spec's fixture, mostly - arrives with the spelling HTTP
      # writes on the wire, and has to read the same way.
      @headers = {}
      headers&.each {|name, value| @headers[name.to_s.downcase] = value }
      @body = body
    end

    def [](name)
      @headers[name.to_s.downcase]
    end

    # A response whose class forbids a body answers nil rather than the
    # empty string: upstream reads that nil as "the server said 304, keep
    # the cached copy" (Gem::RemoteFetcher#cache_update_path).
    def body
      self.class.body_permitted? ? @body : nil
    end

    def read_body
      body
    end

    # Net::HTTP's spelling: the body when the response is a success, the
    # status line as the error when it is not.
    def value
      raise "#{@code} #{@message}" unless @code.start_with?("2")
      body
    end

    def http_version
      "1.1"
    end

    def inspect
      "#<#{self.class.name} code=#{@code} message=#{@message.inspect}>"
    end
  end

  class HTTPInformation < HTTPResponse
    def self.body_permitted?
      false
    end
  end

  class HTTPSuccess < HTTPResponse; end

  class HTTPRedirection < HTTPResponse; end

  class HTTPClientError < HTTPResponse; end

  class HTTPServerError < HTTPResponse; end

  class HTTPContinue < HTTPInformation; end                 # 100
  class HTTPLocalSwitchingProtocol < HTTPInformation; end   # 101 - Net::HTTP's odd name

  class HTTPOK < HTTPSuccess; end                           # 200
  class HTTPCreated < HTTPSuccess; end                      # 201
  class HTTPAccepted < HTTPSuccess; end                     # 202
  class HTTPNonAuthoritativeInformation < HTTPSuccess; end  # 203
  class HTTPNoContent < HTTPSuccess                         # 204
    def self.body_permitted?
      false
    end
  end
  class HTTPResetContent < HTTPSuccess                      # 205
    def self.body_permitted?
      false
    end
  end
  class HTTPPartialContent < HTTPSuccess; end               # 206
  class HTTPMultiStatus < HTTPSuccess; end                  # 207

  class HTTPMovedPermanently < HTTPRedirection; end         # 301
  class HTTPFound < HTTPRedirection; end                    # 302
  class HTTPSeeOther < HTTPRedirection; end                 # 303
  class HTTPNotModified < HTTPRedirection                   # 304
    def self.body_permitted?
      false
    end
  end
  class HTTPTemporaryRedirect < HTTPRedirection; end        # 307
  class HTTPPermanentRedirect < HTTPRedirection; end        # 308

  class HTTPBadRequest < HTTPClientError; end               # 400
  class HTTPUnauthorized < HTTPClientError; end             # 401
  class HTTPPaymentRequired < HTTPClientError; end          # 402
  class HTTPForbidden < HTTPClientError; end                # 403
  class HTTPNotFound < HTTPClientError; end                 # 404
  class HTTPMethodNotAllowed < HTTPClientError; end         # 405
  class HTTPRequestEntityTooLarge < HTTPClientError; end    # 413
  class HTTPRangeNotSatisfiable < HTTPClientError; end      # 416
  class HTTPUnprocessableEntity < HTTPClientError; end      # 422
  class HTTPTooManyRequests < HTTPClientError; end          # 429

  class HTTPInternalServerError < HTTPServerError; end      # 500
  class HTTPNotImplemented < HTTPServerError; end           # 501
  class HTTPBadGateway < HTTPServerError; end               # 502
  class HTTPServiceUnavailable < HTTPServerError; end       # 503
  class HTTPGatewayTimeout < HTTPServerError; end           # 504

  module HTTP
    ##
    # The request the client carries and the code builds: Net::HTTP::Get and
    # Net::HTTP::Head, with the headers a program adds.

    class Request
      attr_reader :path, :headers

      def initialize(path, headers = nil)
        @path = path
        @headers = {}
        headers&.each {|name, value| add_field(name, value) }
      end

      # Net::HTTP's spelling, which upstream's code calls. The names are
      # stored lower case, as the response stores them, because HTTP reads a
      # header the same way whatever case it was given.
      def add_field(name, value)
        @headers[name.to_s.downcase] = value.to_s
      end

      alias_method :[]=, :add_field

      def [](name)
        @headers[name.to_s.downcase]
      end

      # Net::HTTP's spelling, which Bundler's GemRemoteFetcher calls to drop
      # the RubyGems User-Agent when its own is set.
      def delete(name)
        @headers.delete(name.to_s.downcase)
      end

      # Upstream fills this from the URI's userinfo.
      def basic_auth(user, password)
        add_field "Authorization", "Basic #{Base64.strict_encode64("#{user}:#{password}")}"
      end
    end

    class Get < Request
      def http_method_name
        "GET"
      end
    end

    class Head < Request
      def http_method_name
        "HEAD"
      end
    end

    ##
    # The platform seam's answer, turned into one of the response classes
    # above. Its body arrives as an ArrayBuffer, so it becomes a String of
    # one character per byte - the way Opal holds a binary String, the way
    # File.binread answers one - labelled, not decoded.

    def self.response_from(result)
      folded = {}
      # A header that appears more than once is joined, as Net::HTTP does it,
      # because that is what the ported code reads back with response[name].
      # fetch hands the entries out lower-cased already.
      `result.headers`.each do |name, value|
        name = name.downcase
        folded[name] = folded.key?(name) ? "#{folded[name]}, #{value}" : value
      end
      status = `result.status`
      message = `result.statusText || ""`
      body = body_from(`result.body`)
      response_for(status, message, folded, body)
    end

    # The ArrayBuffer goes through an IO::Buffer that only points at it
    # (EXTERNAL), and get_raw_string - not get_string, which strips the
    # leading NULs a binary body can start with - labels the bytes BINARY,
    # one character per byte.
    def self.body_from(arraybuffer)
      %x{
        if (arraybuffer === undefined || arraybuffer === null) return "";
        var buffer = #{::IO::Buffer}.$new(nil, #{::IO::Buffer::EXTERNAL});
        buffer.data_view = new DataView(arraybuffer);
        return buffer.$get_raw_string(0, nil, #{::Encoding::BINARY});
      }
    end

    CODE_TO_CLASS = {
      100 => HTTPContinue,
      101 => HTTPLocalSwitchingProtocol,
      200 => HTTPOK,
      201 => HTTPCreated,
      202 => HTTPAccepted,
      203 => HTTPNonAuthoritativeInformation,
      204 => HTTPNoContent,
      205 => HTTPResetContent,
      206 => HTTPPartialContent,
      207 => HTTPMultiStatus,
      301 => HTTPMovedPermanently,
      302 => HTTPFound,
      303 => HTTPSeeOther,
      304 => HTTPNotModified,
      307 => HTTPTemporaryRedirect,
      308 => HTTPPermanentRedirect,
      400 => HTTPBadRequest,
      401 => HTTPUnauthorized,
      402 => HTTPPaymentRequired,
      403 => HTTPForbidden,
      404 => HTTPNotFound,
      405 => HTTPMethodNotAllowed,
      413 => HTTPRequestEntityTooLarge,
      416 => HTTPRangeNotSatisfiable,
      422 => HTTPUnprocessableEntity,
      429 => HTTPTooManyRequests,
      500 => HTTPInternalServerError,
      501 => HTTPNotImplemented,
      502 => HTTPBadGateway,
      503 => HTTPServiceUnavailable,
      504 => HTTPGatewayTimeout,
    }.freeze
    private_constant :CODE_TO_CLASS

    # Net::HTTP answers the class for a code it knows and the class of its
    # range for one it does not; this does the same, and calls anything
    # outside the ranges a server error.
    def self.response_for(code, message, headers, body)
      code = code.to_i
      klass = CODE_TO_CLASS[code] ||
        case code
        when 100..199 then HTTPInformation
        when 200..299 then HTTPSuccess
        when 300..399 then HTTPRedirection
        when 400..499 then HTTPClientError
        when 500..599 then HTTPServerError
        else HTTPServerError
        end
      klass.new(code, message, headers, body)
    end
  end
end
