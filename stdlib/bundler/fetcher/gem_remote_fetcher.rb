# frozen_string_literal: true
# await: *__await__*

require "rubygems/remote_fetcher"

module Bundler
  class Fetcher
    class GemRemoteFetcher < Gem::RemoteFetcher
      # Opal: upstream's initialize then sets @pool_size (the Gem::Request
      # pool width) and appends ssl_ca_cert to @cert_files; the port's
      # RemoteFetcher has neither - the client's transport keeps its
      # connections in the platform and Node verifies TLS against its own
      # trust store - so those two lines drop and the call stays.
      def initialize(*)
        super
      end

      # Opal: the superclass request awaits the async client, so the super
      # answer is adopted here; the await list names __await__ rather than
      # request, since the name would also match this very method's own
      # calls of it (self-poisoning).
      def request(*args)
        super do |req|
          req.delete("User-Agent") if headers["User-Agent"]
          yield req if block_given?
        end.__await__
      end
    end
  end
end
