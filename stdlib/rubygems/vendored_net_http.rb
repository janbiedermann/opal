# backtick_javascript: true
# frozen_string_literal: true

# The Gem::Net namespace of the gem port: the upstream net-http names the
# ported RubyGems code reads requests and responses through.
#
# Opal: upstream vendors its own net-http under Gem::Net. This port aliases the
# namespace onto the stdlib's own (stdlib/net/http.rb, Net::HTTP::Client and the
# Net::HTTPXxx response family), so the ported code reads the very classes the
# async client answers: `case response when Gem::Net::HTTPNotModified`,
# response["Location"], response.body, response.class.body_permitted?.
# Gem::RemoteFetcher#request drives those requests through Net::HTTP::Client.
#
# Gem::HTTPTransport below is the port's older, synchronous transport: the
# embedded http.cjs run on a Node Worker (see lib/opal/gems/http.cjs). The
# RubyGems fetcher no longer uses it; Bundler's fetcher stack still does until
# it moves onto the client too, and it keeps the shape that stack reads
# (HTTPTransport.fetch/fetch_all/close/available? answering a
# Gem::Net::HTTPResponse). It is deleted once no consumer is left.

require "timeout"
require "net/http"
require_relative "exceptions"

module Gem
  # The name upstream's rescue lists use (it comes from the timeout library it
  # vendors); the timeout itself is raised by whichever transport ran.
  Timeout = ::Timeout

  # The upstream net-http namespace, now the stdlib's own. The request verbs
  # (Net::HTTP::Get/Head), the status classes and the response base all come
  # from stdlib/net/http/response.rb.
  Net = ::Net

  ##
  # The old synchronous seam: the embedded http.cjs, run once, and the answer
  # wrapped as a Gem::Net::HTTPResponse. Kept for the consumers that have not
  # moved onto Net::HTTP::Client yet.

  module HTTPTransport
    DEFAULT_TIMEOUT = 30_000 # ms, what a fetch may take before it is aborted

    class TransportMissing < Gem::Exception; end

    class << self
      ##
      # Fetches +url+ and answers a Gem::Net::HTTPResponse. A request that
      # never completed answers a Gem::RemoteFetcher::FetchError, which is what
      # upstream's callers rescue around a read.

      def fetch(url, method: "GET", headers: {}, body: nil, timeout: nil)
        request = build_request(url, method, headers, body, timeout)
        # The transport is a plain JavaScript module, so its methods are called
        # in JavaScript: a Ruby send would look for $fetch and find nothing.
        result = `#{transport}.fetch(request)`
        response_for_result(result, url)
      end

      ##
      # A whole batch in one Worker round trip. Each request is a Hash of the
      # same keys #fetch takes.

      def fetch_all(requests)
        built = requests.map do |request|
          build_request(request[:url], request.fetch(:method, "GET"),
            request.fetch(:headers, {}), request[:body], request[:timeout])
        end

        results = `#{transport}.fetchAll(built)`
        results.map do |result|
          response_for_result(result, `result.url || ""`)
        end
      end

      def close
        # The truthiness test is on purpose: #nil? would be a send, and the
        # transport is a JavaScript module rather than an Opal object.
        return unless @transport
        `#{@transport}.close()`
        @transport = nil
      end

      # A platform with neither the embedded transport nor the file beside it
      # (a browser runner) cannot fetch at all; the specs use this to say so
      # rather than fail.
      def available?
        !transport_source.nil?
      end

      private

      def response_for_result(result, url)
        if `result.error !== undefined && result.error !== null`
          name = `result.error.name || "Error"`
          problem = `result.error.message || "fetch failed"`
          # undici's own message for a socket failure is "fetch failed"; the
          # cause carries what actually went wrong (ECONNREFUSED, ENOTFOUND).
          detail = `result.error.cause ? (result.error.cause.code || result.error.cause.message || "") : ""`
          raise Gem::RemoteFetcher::FetchError.new("#{name}: #{problem}#{detail.empty? ? "" : " (#{detail})"}", url)
        end
        response_from_transport(result)
      end

      # The Worker's answer turned into one of the Net::HTTPXxx classes. The
      # Worker hands the body back as one character per byte - the way Opal
      # holds a binary String, the way File.binread answers one - so it is
      # labelled, not decoded. (Net::HTTP.response_from expects the fetch
      # seam's ArrayBuffer body instead, which is what the async client hands
      # it; this transport's Worker answers a plain string.)
      def response_from_transport(result)
        folded = {}
        # A header that appears more than once is joined, as Net::HTTP does it,
        # because that is what the ported code reads back with response[name].
        `result.headers`.each do |name, value|
          name = name.downcase
          folded[name] = folded.key?(name) ? "#{folded[name]}, #{value}" : value
        end
        body = `Opal.str(result.body === undefined || result.body === null ? "" : result.body, "BINARY")`
        ::Net::HTTP.response_for(`result.status`, `result.statusText || ""`, folded, body)
      end

      def transport
        @transport ||= begin
          enable_env_proxy
          src = transport_source
          unless src
            raise TransportMissing,
              "no HTTP transport: lib/opal/gems/http.cjs is neither embedded in this program nor readable from here"
          end
          # Opal: the transport arrives as source text - embedded by the bundle
          # tasks, or read off the file in a source-tree run - and runs through
          # `new Function`, because a `require` of it would work in neither
          # place: a single-file executable's require() answers only built-in
          # modules, and a compiled bundle has no directory to resolve a path
          # against either. The module is CommonJS and its only require is
          # node:worker_threads, which even the executable's require answers.
          `((function (src) { var mod = { exports: {} }; new Function("require", "module", "exports", src)(require, mod, mod.exports); return mod.exports })(String(#{src})))`
        end
      end

      # Node's fetch obeys the proxy variables only when it is told to, and
      # upstream RubyGems obeys them by default, so the port turns the switch on
      # when one of them is set. It has to happen before the Worker is created,
      # which is what reads the environment.
      def enable_env_proxy
        return if ENV["NODE_USE_ENV_PROXY"]
        return unless ENV.keys.any? {|name| /\A(?:http|https|no)_proxy\z/i.match?(name) }
        ENV["NODE_USE_ENV_PROXY"] = "1"
      end

      # The source arrives one of two ways: a compiled bundle embeds it as the
      # OPAL_HTTP_TRANSPORT constant (tasks/{ruby,gem,bundler}/bundle.mjs bake
      # it beside OPAL_COMPILER_KEY), and a source-tree run - exe/opal, the
      # runners, MSpec - reads the file.
      def transport_source
        return OPAL_HTTP_TRANSPORT if defined?(OPAL_HTTP_TRANSPORT)
        path = transport_path
        path && File.read(path)
      end

      # Which file to read when nothing is embedded. A program compiled from
      # source no longer knows where its libraries sat: `__dir__` inside a
      # required file names the load path's entry ("rubygems"), not a
      # directory. The node runner exports OPAL_HOME for this checkout, and the
      # current directory is the repository in most development runs.
      def transport_path
        home = ENV["OPAL_HOME"]
        paths = [File.join(".", "lib", "opal", "gems", "http.cjs")]
        paths.unshift File.join(home, "lib", "opal", "gems", "http.cjs") if home
        paths.find {|path| File.exist?(path) }
      end

      # fetch answers UND_ERR_INVALID_ARG for a header it keeps hold of itself,
      # and the two upstream's Request#fetch adds - Connection and Keep-Alive -
      # are exactly that here: the Worker's agent is what stays connected, so
      # the pair is dropped on the way out rather than sent.
      FORBIDDEN_HEADERS = %w[
        connection keep-alive content-length transfer-encoding upgrade te trailer
        via proxy-connection date host referer sec-websocket-key sec-websocket-version
      ].freeze
      private_constant :FORBIDDEN_HEADERS

      def build_request(url, method, headers, body, timeout)
        pairs = headers.to_a.filter_map do |name, value|
          [name.to_s, value.to_s] unless FORBIDDEN_HEADERS.include?(name.to_s.downcase)
        end
        %x{
          return {
            url: url,
            method: method,
            headers: Object.fromEntries(pairs),
            body: body === nil ? undefined : body,
            timeout: timeout === nil ? #{DEFAULT_TIMEOUT} : timeout,
          };
        }
      end
    end
  end
end
