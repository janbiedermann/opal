# frozen_string_literal: true
# await: fetch, fetch_gem_infos, in_parallel, info, available?, reset!, deq, bind_call

require_relative "base"
require_relative "../retry"
require_relative "../worker"
require "rubygems/compact_index_client"

# Route the client's filesystem access through Bundler's helper so
# permission problems raise friendly Bundler errors. The respond_to?
# check covers a host RubyGems that already loaded its own copy of the
# client from before the hook existed.
if Gem::CompactIndexClient.respond_to?(:filesystem_access=)
  Gem::CompactIndexClient.filesystem_access = Bundler::SharedHelpers.method(:filesystem_access)
end

module Bundler
  class Fetcher
    class CompactIndex < Base
      def self.compact_index_request(method_name)
        method = instance_method(method_name)
        undef_method(method_name)
        define_method(method_name) do |*args, &blk|
          method.bind_call(self, *args, &blk)
        rescue NetworkDownError, Gem::CompactIndexClient::Updater::MismatchedChecksumError => e
          raise HTTPError, e.message
        rescue AuthenticationRequiredError, BadAuthenticationError
          # Fail since we got a 401 from the server.
          raise
        rescue HTTPError, Gem::CompactIndexClient::Error => e
          Bundler.ui.trace(e)
          nil
        end
      end

      def specs(gem_names)
        specs_for_names(gem_names)
      end
      compact_index_request :specs

      def specs_for_names(gem_names)
        gem_info = []
        complete_gems = []
        remaining_gems = gem_names.dup

        until remaining_gems.empty?
          log_specs { "Looking up gems #{remaining_gems.inspect}" }
          deps = fetch_gem_infos(remaining_gems).flatten(1)
          next_gems = deps.flat_map {|d| d[Gem::CompactIndexClient::INFO_DEPS].flat_map(&:first) }.uniq
          deps.each {|dep| gem_info << dep }
          complete_gems.concat(deps.map(&:first)).uniq!
          remaining_gems = next_gems - complete_gems
        end
        @bundle_worker&.stop
        @bundle_worker = nil # reset it.  Not sure if necessary

        gem_info
      end

      def available?
        unless SharedHelpers.md5_available?
          Bundler.ui.debug("FIPS mode is enabled, bundler can't use the CompactIndex API")
          return nil
        end
        # Read info file checksums out of /versions, so we can know if gems are up to date
        compact_index_client.available?
      rescue Gem::CompactIndexClient::Updater::MismatchedChecksumError => e
        Bundler.ui.debug(e.message)
        nil
      end
      compact_index_request :available?

      def api_fetcher?
        true
      end

      # The client holds the parsed checksums of all info files in the
      # index. Dropping it is always safe because it is rebuilt from the
      # local cache on demand.
      def release_resolution_memory!
        @compact_index_client = nil
      end

      private

      def compact_index_client
        @compact_index_client ||=
          SharedHelpers.filesystem_access(cache_path) do
            Gem::CompactIndexClient.new(cache_path, client_fetcher)
          end
      end

      def fetch_gem_infos(names)
        # Create the client and update the versions file on this thread.
        # Otherwise the workers race to lazily create the client and update
        # the versions file concurrently, e.g. when the client was released
        # after resolution and is being rebuilt for `bundle cache`.
        compact_index_client.available?

        in_parallel(names) {|name| compact_index_client.info(name) }
      rescue TooManyRequestsError # rubygems.org is rate limiting us, slow down.
        @bundle_worker&.stop
        @bundle_worker = nil # reset it.  Not sure if necessary
        compact_index_client.reset!
        # Opal: info awaits the network; an iterator block doing it would
        # compile to an async arrow whose Promises the iterator drops, so
        # this drain is an index loop in this frame.
        out = []
        i = 0
        while i < names.length
          out << compact_index_client.info(names[i])
          i += 1
        end
        out
      end

      # Opal (async pass): the Worker's deq awaits the job function (the
      # info fetch), so both calls are awaited in this frame; the inputs.map
      # block of upstream becomes an index loop for the same reason blocks
      # with awaits are invisible to sync iterators.
      def in_parallel(inputs, &blk)
        func = lambda {|object, _index| blk.call(object) }
        worker = bundle_worker(func)
        i = 0
        while i < inputs.length
          worker.enq(inputs[i])
          i += 1
        end
        out = []
        i = 0
        while i < inputs.length
          out << worker.deq
          i += 1
        end
        out
      end

      def bundle_worker(func = nil)
        @bundle_worker ||= begin
          worker_name = "Compact Index (#{display_uri.host})"
          Bundler::Worker.new(Bundler.settings.processor_count, worker_name, func)
        end
        @bundle_worker.tap do |worker|
          worker.instance_variable_set(:@func, func) if func
        end
      end

      def cache_path
        Bundler.user_cache.join("compact_index", remote.cache_slug)
      end

      def client_fetcher
        ClientFetcher.new(self, Bundler.ui)
      end

      ClientFetcher = Struct.new(:fetcher, :ui) do
        def call(path, headers)
          fetcher.downloader.fetch(fetcher.fetch_uri + path, headers)
        rescue NetworkDownError => e
          raise unless headers["If-None-Match"]
          ui.warn "Using the cached data for the new index because of a network error: #{e}"
          # Opal: the port's response shim (rubygems/vendored_net_http.rb)
          # builds its header hash in the constructor and takes four arguments,
          # where upstream passes three to Net::HTTP's own NotModified.
          Gem::Net::HTTPNotModified.new(304, "", {}, nil)
        end
      end
    end
  end
end
