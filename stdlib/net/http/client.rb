# backtick_javascript: true
# frozen_string_literal: true
# helpers: platform

require "promise/v2"
require_relative "response"

# Net::HTTP::Client: the generic Opal HTTP client, async end to end.
#
# Every method answers a PromiseV2 (stdlib/promise/v2.rb, bridged to the
# JavaScript Promise) that resolves to a Net::HTTPXxx response - see
# net/http/response.rb - or rejects with a Net::HTTP::Error subclass. The
# transport is one platform seam, Opal.platform.http_request (set in
# opal/runtime/platform_support.js where fetch and AbortController exist),
# so the client runs the same on Node.js and in a browser; a platform
# without it answers available? false.
#
# In an await-capable file (see docs/async.md) the Promise reads as a
# value: `client.get(url).await`. The Promise itself is the canonical
# interface everywhere else:
#
#   Net::HTTP::Client.get(url).then {|response| ... }.fail {|error| ... }
#
# Redirects are not followed by default: rubygems and bundler follow them
# themselves, checking the Location header, refusing a step down from https
# and keeping the origin's credentials. Pass redirects: :follow to let
# fetch follow them - on browsers :manual answers an opaque redirect (no
# status, no headers) in CORS mode, so a browser-side consumer must use
# :follow.

module Net
  module HTTP
    ##
    # Errors of the client: everything the transport rejects with, mapped to
    # a Ruby exception - a request that never completed, or completed too
    # late. Callers that want upstream's spelling keep turning these into
    # their own FetchError-like class, as Gem::RemoteFetcher does.

    class Error < StandardError; end

    # The request could not reach the server, or the connection failed.
    class ConnectionError < Error; end

    # The request outlived its timeout and was aborted.
    class TimeoutError < Error; end

    class Client
      # ms a fetch may take before the client aborts it.
      DEFAULT_TIMEOUT = 30_000

      # fetch (the seam on every platform) answers an error for a header it
      # keeps hold of itself, and the pair upstream's Request#fetch adds -
      # Connection and Keep-Alive - is exactly that: the connection cache is
      # what stays connected, so the pair is dropped on the way out rather
      # than sent.
      FORBIDDEN_HEADERS = %w[
        connection keep-alive content-length transfer-encoding upgrade te trailer
        via proxy-connection date host referer sec-websocket-key sec-websocket-version
      ].freeze

      class << self
        ##
        # A platform can fetch when its driver offers the seam; the specs use
        # this to say "no network here" rather than fail.

        def available?
          `typeof($platform.http_request) === "function"`
        end

        # The class-level convenience methods below run through a fresh
        # client; the connection cache lives in the platform, not here, so
        # there is nothing to tear down. Gem::RemoteFetcher#close_all calls
        # this and can keep doing so.
        def close
          nil
        end

        # Node's fetch obeys the proxy variables only when it is told to, and
        # upstream RubyGems obeys them by default, so the client turns the
        # switch on when one of them is set. It has to happen before the
        # first fetch reads the environment. On a browser the variable means
        # nothing, and setting it is harmless.
        def enable_env_proxy
          return if ENV["NODE_USE_ENV_PROXY"]
          return unless ENV.keys.any? {|name| /\A(?:http|https|no)_proxy\z/i.match?(name) }
          ENV["NODE_USE_ENV_PROXY"] = "1"
        end

        def get(url, headers: nil, timeout: nil, redirects: nil)
          new.get(url, headers: headers, timeout: timeout, redirects: redirects)
        end

        def head(url, headers: nil, timeout: nil, redirects: nil)
          new.head(url, headers: headers, timeout: timeout, redirects: redirects)
        end

        def post(url, body, headers: nil, timeout: nil, redirects: nil)
          new.post(url, body, headers: headers, timeout: timeout, redirects: redirects)
        end

        def request(method:, url:, headers: nil, body: nil, timeout: nil, redirects: nil)
          new.request(method: method, url: url, headers: headers, body: body,
            timeout: timeout, redirects: redirects)
        end

        ##
        # A whole batch in one Promise: the compact index update asks for
        # names, info and versions one after another. Each request is a Hash
        # of the same keywords #request takes; the Promise resolves to the
        # responses in the same order. Sequential, as the requests ask for
        # one another's answers on the server side anyway - there are no
        # Ruby threads to fetch in parallel.

        def fetch_all(requests)
          client = new
          responses = []
          chain = PromiseV2.resolve(nil)
          requests.each do |request|
            chain = chain.then do
              client.request(method: request.fetch(:method, "GET"), url: request[:url],
                headers: request[:headers], body: request[:body],
                timeout: request[:timeout], redirects: request[:redirects])
            end.then {|response| responses << response }
          end
          chain.then { responses }
        end
      end

      def initialize(timeout: nil, headers: {})
        @timeout = timeout
        @headers = headers
      end

      def available?
        self.class.available?
      end

      def close
        nil
      end

      def get(url, headers: nil, timeout: nil, redirects: nil)
        request(method: "GET", url: url, headers: headers, timeout: timeout, redirects: redirects)
      end

      def head(url, headers: nil, timeout: nil, redirects: nil)
        request(method: "HEAD", url: url, headers: headers, timeout: timeout, redirects: redirects)
      end

      def post(url, body, headers: nil, timeout: nil, redirects: nil)
        request(method: "POST", url: url, body: body, headers: headers, timeout: timeout,
          redirects: redirects)
      end

      ##
      # Runs one request and answers a PromiseV2 of the response. The
      # Promise rejects with Net::HTTP::ConnectionError (or
      # Net::HTTP::TimeoutError once the timeout aborts the fetch).

      def request(method:, url:, headers: nil, body: nil, timeout: nil, redirects: nil)
        raise ArgumentError, "url is required" if url.nil?
        timeout = @timeout.nil? ? DEFAULT_TIMEOUT : @timeout if timeout.nil?
        redirects = :manual if redirects.nil?
        merged = @headers.empty? ? (headers || {}) : (headers ? @headers.merge(headers) : @headers)
        self.class.enable_env_proxy
        request_js = build_request(method, url, merged, body, timeout, redirects)
        # The seam answers a native Promise - PromiseV2 *is* the JavaScript
        # Promise class, so $then/$fail reach it - and rejects with a
        # JavaScript error. #fail comes first: it turns the seam's error into
        # a Ruby one (the errors raised after it - a bad response class, say
        # - then travel untouched), and #then wraps the answer.
        `$platform.http_request(#{request_js})`
          .fail {|err| raise wrap_error(err, timeout) }
          .then {|result| HTTP.response_from(result) }
      end

      private

      def build_request(method, url, headers, body, timeout, redirects)
        pairs = headers_to_pairs(headers)
        bytes = body_bytes(body)
        redirect = redirects == :follow ? "follow" : "manual"
        %x{
          var request = {
            // an Opal string can be a boxed String object, which node's fs
            // and fetch both misread; String() unwraps it.
            url: String(#{url}),
            method: String(#{method}),
            headers: {},
            body: #{bytes} === nil ? undefined : #{bytes},
            timeout: #{timeout},
            redirect: redirect,
          };
          for (var i = 0; i < pairs.length; i++) {
            request.headers[pairs[i][0]] = String(pairs[i][1]);
          }
          return request;
        }
      end

      # The fetch forbidden-header list, applied before the request leaves
      # Ruby; the names travel lower-cased, as fetch lower-cases them too.
      def headers_to_pairs(headers)
        pairs = []
        headers.each do |name, value|
          name = name.to_s.downcase
          next if FORBIDDEN_HEADERS.include?(name)
          pairs << [name, value.to_s]
        end
        pairs
      end

      # The body travels as bytes, not as a fetch string body: a String the
      # transport handed over as text would be UTF-8-encoded whatever its
      # encoding label said. IO::Buffer.for copies the string's own bytes -
      # UTF-8 bytes for a UTF-8 String, one byte per character for a binary
      # one - and its DataView is what fetch sends. The string goes over as
      # it is (boxed or not): String() would unwrap it, and unwrapping drops
      # the BINARY label that tells IO::Buffer.for which bytes to take.
      def body_bytes(body)
        return nil if body.nil?
        return body unless body.is_a?(String)
        `#{::IO::Buffer}.$for(#{body}).data_view`
      end

      # The seam rejects with the fetch error; undici wraps the socket
      # failure - a refused port and a name that did not resolve both say
      # only "fetch failed" until the cause is read - and the seam marks the
      # error it aborts a timed-out fetch with.
      def wrap_error(err, timeout)
        if `err && err.httpTimedOut`
          TimeoutError.new("timed out after #{timeout} ms")
        else
          name = `err && err.name || "Error"`
          problem = `err && err.message || String(err)`
          detail = `err && err.cause ? (err.cause.code || err.cause.message || "") : ""`
          ConnectionError.new("#{name}: #{problem}#{detail.empty? ? "" : " (#{detail})"}")
        end
      end
    end
  end
end
