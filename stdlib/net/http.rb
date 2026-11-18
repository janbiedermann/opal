# Entry point for the generic Opal HTTP client library.
#
#   require 'net/http'
#
# Provides Net::HTTP::Client, an async (Promise-based) HTTP client over the
# platform seam (Opal.platform.http_request), and the Net::HTTPXxx response
# classes a request answers. The client works the same on Node.js and in
# browsers; the transport (fetch + AbortController) lives in the platform
# drivers (opal/runtime), not here.
#
# The async server is a separate entry point: require 'net/http/server'.
#
# See ASYNC_HTTP.md for the design and docs/async.md for the Promise/await
# patterns this API expects callers to use.

require_relative 'http/response'
require_relative 'http/client'
