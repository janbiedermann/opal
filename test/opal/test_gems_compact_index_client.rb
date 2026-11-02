# frozen_string_literal: true
# await: *await*

# The compact index client (the successor of
# spec/opal/gems/compact_index_client_spec.rb): the files it keeps, the
# conditional requests that keep them small, and the parsing of the three
# index files. The fetcher here is a stand-in, so the tests say what the
# client does rather than what a server answers; the client's own fetcher
# (HTTPFetcher) runs in front of a stand-in RemoteFetcher. Everything is
# offline: the client methods still answer Promises, so every call is
# awaited - no server needed.

require "test/unit"
require "await"
require "digest"
require "fileutils"
require "rubygems"
require "rubygems/compact_index_client"

class FakeFetcher
  attr_reader :calls

  # the routes are the paths the client asks for, named the way the compact
  # index names them; a route that carries an ETag answers 304 to the request
  # that comes back with it, as the fixture server of the remote tests does.
  # call stays synchronous: the updater awaits it, and await passes a plain
  # value straight through.
  def initialize(routes)
    @routes = routes
    @calls = []
  end

  def call(path, headers = {})
    @calls << [path, headers]
    route = @routes.fetch(path) { raise "no fixture for #{path}" }
    if route[:etag] && headers["If-None-Match"] == route[:etag]
      return Gem::Net::HTTP.response_for(304, "", {}, "")
    end
    response_headers = (route[:headers] || {}).dup
    response_headers["ETag"] = route[:etag] if route[:etag]
    Gem::Net::HTTP.response_for route[:status] || 200, "", response_headers, route[:body].to_s
  end

  def paths
    @calls.map {|(path, _headers)| path }
  end
end

class TestGemsCompactIndexClient < Test::Unit::TestCase
  def setup
    @dir = File.join "tmp", "compact_index-#{Process.pid}"
    @fetcher = nil
  end

  def teardown
    FileUtils.rm_rf @dir
  end

  def info_body
    "1.0.0 \n1.1.0 helper_dep:~> 1.0\n"
  end

  def versions_body
    helper_checksum = Digest::MD5.hexdigest(info_body)
    other_checksum = Digest::MD5.hexdigest("0.1-java\n")
    "helper 1.0.0,1.1.0 #{helper_checksum}\nother 0.1-java #{other_checksum}\n"
  end

  def index_routes
    {
      "names" => { body: "helper\nother\n", etag: '"names-1"' },
      "versions" => { body: versions_body, etag: '"versions-1"' },
      "info/helper" => { body: info_body, etag: '"info-1"' },
      "info/other" => { body: "0.1-java\n" },
    }
  end

  def client(routes, directory = @dir)
    @fetcher = FakeFetcher.new routes
    Gem::CompactIndexClient.new directory, @fetcher
  end

  # the path the cache keeps the ETag of one gem's info file under
  def info_etag_path(name)
    File.join @dir, "info-etags", "#{name}-#{Digest::MD5.hexdigest(name).downcase}"
  end

  def read_info(name)
    File.read File.join(@dir, "info", name)
  end

  def test_reads_the_names_and_the_versions_of_the_index
    gem_client = client index_routes

    names = gem_client.names.await
    versions = gem_client.versions.await

    assert_equal %w[helper other], names
    assert_equal [["helper", "1.0.0"], ["helper", "1.1.0"]], versions["helper"]
    # a platform version is listed with its suffix, and the parser splits it
    assert_equal [["other", "0.1", "java"]], versions["other"]
    assert_equal %w[names versions], @fetcher.paths
  end

  def test_writes_the_files_it_read_under_the_cache_directory
    client(index_routes).versions.await

    assert_equal versions_body, File.read(File.join(@dir, "versions"))
    assert_equal "versions-1", File.read(File.join(@dir, "versions.etag"))
  end

  def test_parses_the_info_line_into_a_version_a_platform_dependencies_and_requirements
    gem_client = client index_routes

    assert_equal [
      ["helper", "1.0.0", nil, [], []],
      ["helper", "1.1.0", nil, [["helper_dep", ["~> 1.0"]]], []],
    ], gem_client.info("helper").await
    assert_equal [["other", "0.1", "java", [], []]], gem_client.info("other").await
  end

  def test_asks_with_the_etag_it_stored_and_keeps_the_cached_file_on_a_304
    client(index_routes).versions.await

    second = client index_routes
    assert_equal [["helper", "1.0.0"], ["helper", "1.1.0"]], second.versions.await["helper"]
    assert_equal "versions", @fetcher.calls.first[0]
    assert_equal '"versions-1"', @fetcher.calls.first[1]["If-None-Match"]
    assert_equal versions_body, File.read(File.join(@dir, "versions"))
  end

  def test_reads_a_cached_info_file_again_only_when_the_versions_index_disagrees_with_it
    client(index_routes).info("helper").await
    assert_equal %w[versions info/helper], @fetcher.paths

    # the cached file hashes to what the versions index says about it, so the
    # second client reads the disk
    second = client index_routes
    assert_equal %w[1.0.0 1.1.0], second.info("helper").await.map {|row| row[1] }
    assert_equal ["versions"], @fetcher.paths

    # an index that disagrees about the checksum sends it back to the server
    routes = index_routes.merge("versions" => { body: "helper 1.0.0,1.1.0 deadbeef\n" })
    third = client routes
    assert_equal %w[1.0.0 1.1.0], third.info("helper").await.map {|row| row[1] }
    assert_equal %w[versions info/helper], @fetcher.paths
  end

  def test_fetches_one_info_file_without_reading_the_versions_index
    gem_client = client index_routes

    assert_equal ["helper", "1.0.0", nil, [], []], gem_client.fetch_info("helper").await.first
    assert_equal ["info/helper"], @fetcher.paths
  end

  def test_appends_the_range_the_server_sends_instead_of_refetching_the_whole_file
    original = "1.0.0 \n"
    tail = "1.1.0\n"
    # the range starts one byte before the end of the cache, so the answer
    # repeats that byte and the updater shaves it off again
    ranged = original[-1] + tail

    FileUtils.mkdir_p File.join(@dir, "info")
    File.write File.join(@dir, "info", "helper"), original
    FileUtils.mkdir_p File.join(@dir, "info-etags")
    File.write info_etag_path("helper"), "info-1"

    routes = index_routes
    routes["info/helper"] = {
      body: ranged, status: 206, etag: '"info-2"',
      headers: { "digest" => "sha-256=:#{Digest(:SHA256).base64digest(original + tail)}:" },
    }

    gem_client = client routes
    assert_equal %w[1.0.0 1.1.0], gem_client.info("helper").await.map {|row| row[1] }
    assert_equal original + tail, read_info("helper")
    assert_equal "bytes=#{original.bytesize - 1}-",
      @fetcher.calls.find {|(path, _headers)| path == "info/helper" }[1]["Range"]
    assert_equal "info-2", File.read(info_etag_path("helper"))
  end

  def test_refuses_an_answer_whose_digest_does_not_match_the_body_it_carried
    FileUtils.mkdir_p File.join(@dir, "info")
    File.write File.join(@dir, "info", "helper"), "1.0.0 \n"
    FileUtils.mkdir_p File.join(@dir, "info-etags")
    File.write info_etag_path("helper"), "info-1"

    routes = index_routes
    routes["info/helper"] = { body: "1.1.0\n", status: 206, headers: { "digest" => "sha-256=:not the digest:" } }

    gem_client = client routes
    error = nil
    begin
      gem_client.info("helper").await
    rescue Gem::CompactIndexClient::Updater::MismatchedChecksumError => e
      error = e
    end
    assert_kind_of Gem::CompactIndexClient::Updater::MismatchedChecksumError, error
    assert_match(/does not match the checksum/, error.message)
  end

  def test_writes_the_whole_file_back_when_the_server_answers_a_range_with_the_file
    routes = index_routes.merge("info/helper" => { body: "1.0.0 \n1.1.0\n", status: 200 })

    FileUtils.mkdir_p File.join(@dir, "info")
    File.write File.join(@dir, "info", "helper"), "stale"

    gem_client = client routes
    assert_equal %w[1.0.0 1.1.0], gem_client.info("helper").await.map {|row| row[1] }
    assert_equal "1.0.0 \n1.1.0\n", read_info("helper")
  end

  def test_says_it_is_available_only_when_the_versions_index_lists_something
    assert_equal false, client(index_routes.merge("versions" => { body: "" })).available?.await
    assert_equal true, client(index_routes).available?.await
  end

  def test_forgets_what_it_fetched_on_reset_and_fetches_it_again
    gem_client = client index_routes
    gem_client.names.await
    gem_client.names.await
    assert_equal ["names"], @fetcher.paths

    gem_client.reset!
    gem_client.names.await
    assert_equal %w[names names], @fetcher.paths
  end
end

class TestGemsCompactIndexHTTPFetcher < Test::Unit::TestCase
  # the fetcher in front of the client, and a stand-in RemoteFetcher in front of
  # that: the stand-in answers in the classes the compact index code reads a
  # response through, so the redirects and refusals below are the ported ones

  class FakeRemoteFetcher
    attr_reader :requests

    def initialize(responses)
      @responses = responses
      @requests = []
    end

    def request(uri, request_class, last_modified = nil)
      request = request_class.new uri
      yield request if block_given?
      @requests << [uri.to_s, request.headers]
      @responses.shift or raise "no response left for #{uri}"
    end
  end

  def setup
    @remote = nil
  end

  def fetcher(responses, base = "https://example.test/")
    @remote = FakeRemoteFetcher.new responses
    Gem::CompactIndexClient::HTTPFetcher.new base, @remote
  end

  def response(status, body = "", headers = {})
    Gem::Net::HTTP.response_for status, "", headers, body
  end

  def test_keeps_the_base_uri_of_the_index_and_makes_the_path_relative_to_it
    fetcher([response(200, "index")]).call("versions").await

    assert_equal "https://example.test/versions", @remote.requests.first[0]
  end

  def test_hands_the_headers_it_was_given_to_the_request
    fetcher([response(200, "index")]).call("versions", "Range" => "bytes=4-").await

    assert_equal "bytes=4-", @remote.requests.first[1]["range"]
  end

  def test_follows_a_redirect_and_carries_the_credentials_of_the_uri_across_it
    fetcher([response(301, "", "location" => "https://example.test/moved/versions"),
             response(200, "index")], "https://usr:pass@example.test/").call("versions").await

    assert_equal [
      "https://usr:pass@example.test/versions",
      "https://usr:pass@example.test/moved/versions",
    ], @remote.requests.map(&:first)
  end

  def test_refuses_a_redirect_that_leaves_https
    error = nil
    begin
      fetcher([response(302, "", "location" => "http://example.test/versions")]).call("versions").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/non-https resource/, error.message)
  end

  def test_stops_after_ten_redirects
    responses = Array.new(11) { response(302, "", "location" => "/again") }
    error = nil
    begin
      fetcher(responses).call("versions").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/too many redirects/, error.message)
  end

  def test_names_what_the_server_said_when_it_answers_an_error
    error = nil
    begin
      fetcher([response(404, "gone", "x-error-message" => "no such gem")]).call("versions").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/bad response no such gem 404/, error.message)
  end

  def test_refuses_an_answer_with_no_body_where_the_cache_is_written_from_one
    error = nil
    begin
      fetcher([response(204)]).call("versions").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/bad response/, error.message)
  end

  def test_asks_again_without_the_range_when_the_local_cache_is_longer_than_the_file
    fetcher([response(416), response(200, "whole file")])
      .call("versions", "Range" => "bytes=100-", "If-None-Match" => '"x"').await

    assert_equal 2, @remote.requests.size
    assert_nil @remote.requests.last[1]["range"]
    assert_nil @remote.requests.last[1]["if-none-match"]
  end
end
