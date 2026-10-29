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
# The port's older synchronous transport (the embedded http.cjs run on a Node
# Worker) is gone with the async pass: every fetcher runs on the client and
# its platform seam (Opal.platform.http_request).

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
end
