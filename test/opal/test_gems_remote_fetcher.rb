# frozen_string_literal: true
# await: *await*

# The async reader half of Gem::RemoteFetcher, over the in-process fixture
# server of test/gems_http_fixture.rb (the successor of
# spec/opal/gems/remote_fetcher_spec.rb, which ran against the Worker fixture
# every fetch used to block the loop of). The server is a node capability, so
# every example skips on the browser runners.
#
# The Gem::Net names the ported code reads an answer through are pinned here
# too - they need no server.

require "test/unit"
require "await"
require "fileutils"
require "rubygems"
require "rubygems/remote_fetcher"
require "gems_http_fixture"

class TestGemsRemoteFetcher < Test::Unit::TestCase
  def setup
    skip "this platform has no HTTP server" unless Net::HTTP::Server.supported?
    GemsHTTPFixture.start.await
    @base = GemsHTTPFixture.base
    @fetcher = Gem::RemoteFetcher.new
    @dir = scratch("gems_remote_fetcher")
  end

  def teardown
    @fetcher.close_all
    GemsHTTPFixture.stop
    FileUtils.rm_rf @dir
  end

  def scratch(name)
    # absolute: the gem builders chdir into a source directory before moving
    # the built .gem, and a relative directory would then resolve against the
    # changed cwd (File.expand_path, like the platform, follows process.cwd)
    dir = File.expand_path File.join("tmp", "#{name}-#{Process.pid}")
    FileUtils.mkdir_p dir
    dir
  end

  def test_reads_a_body
    assert_equal "rake,13.2.1\nrake,13.1.0\n",
      @fetcher.fetch_path("#{@base}/info/rake").await
  end

  def test_keeps_the_bytes_of_a_body_and_labels_it_binary
    data = @fetcher.fetch_path("#{@base}/bytes").await
    assert_equal [0x00, 0xff, 0xc3, 0xa9, 0x41], data.bytes
    assert_equal 5, data.size
    assert_equal ::Encoding::BINARY, data.encoding
  end

  def test_answers_the_response_not_the_body_for_a_head_request
    response = @fetcher.fetch_path("#{@base}/info/rake", nil, true).await
    assert_kind_of Gem::Net::HTTPOK, response
    assert_equal "200", response.code
    assert_equal "", response.body
  end

  def test_follows_a_redirect_to_a_relative_location
    assert_equal "rake,13.2.1\nrake,13.1.0\n",
      @fetcher.fetch_path("#{@base}/redirect-once").await
  end

  def test_stops_following_a_redirect_after_ten_hops
    error = nil
    begin
      @fetcher.fetch_path("#{@base}/redirect-loop").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/too many redirects/, error.message)
  end

  def test_refuses_a_redirect_with_no_location_to_follow
    error = nil
    begin
      @fetcher.fetch_path("#{@base}/redirect-no-location").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/no redirect location/, error.message)
  end

  def test_raises_with_the_status_and_the_server_x_error_message_header
    error = nil
    begin
      @fetcher.fetch_path("#{@base}/missing").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/Bad response no such gem 404/, error.message)
  end

  def test_gunzips_a_body_whose_url_ends_in_gz
    routes = {
      "/versions.4.gz" => { body: Gem::Util.gzip("the index"), type: "application/octet-stream" },
    }
    GemsHTTPFixture.stop
    GemsHTTPFixture.start(routes).await
    @base = GemsHTTPFixture.base
    assert_equal "the index", @fetcher.fetch_path("#{@base}/versions.4.gz").await
  end

  def test_keeps_a_cached_copy_when_the_server_answers_304
    path = File.join @dir, "cond.txt"
    File.write path, "kept"

    mtime = File.stat(path).mtime
    data = @fetcher.cache_update_path("#{@base}/cond", path)
    assert_equal "kept", data.await
    assert_equal "kept", File.read(path)
    assert_kind_of Time, mtime
  end

  def test_sends_if_modified_since_for_the_mtime_it_was_given
    path = File.join @dir, "echo.txt"
    File.write path, "stale"

    data = @fetcher.cache_update_path("#{@base}/echo", path).await
    assert_includes data, "if-modified-since="
  end

  def test_sends_the_rubygems_user_agent
    echo = @fetcher.fetch_path("#{@base}/echo").await
    assert_includes echo, "user-agent=RubyGems/#{Gem::VERSION} "
  end

  def test_does_not_send_the_keep_alive_pair_the_transport_keeps_for_itself
    echo = @fetcher.fetch_path("#{@base}/echo").await
    refute_includes echo, "keep-alive=30"
  end

  def test_sends_the_credentials_of_the_uri_as_basic_auth
    port = GemsHTTPFixture.port
    authorized = @fetcher.fetch_path("http://usr:p%2Fss@127.0.0.1:#{port}/auth").await
    assert_equal "authorized", authorized

    error = nil
    begin
      @fetcher.fetch_path("#{@base}/auth").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/Bad response Unauthorized 401/, error.message)
  end

  def test_redacts_the_credentials_of_a_uri_in_a_fetch_error
    port = GemsHTTPFixture.port
    error = nil
    begin
      @fetcher.fetch_path("http://usr:secret@127.0.0.1:#{port}/missing").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    refute_includes error.message, "secret"
    assert_includes error.uri, "REDACTED"
    assert_includes error.original_uri, "secret"
  end

  def test_names_what_went_wrong_when_the_host_cannot_be_found
    error = nil
    begin
      @fetcher.fetch_path("http://no-such-host.invalid/x").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/ENOTFOUND/, error.message)
  end

  def test_refuses_an_s3_source
    error = nil
    begin
      Gem::RemoteFetcher.new.fetch_path("s3://bucket/gems/x.gem").await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/s3 sources are not supported/, error.message)
  end

  def test_refuses_a_scheme_it_does_not_know
    error = nil
    begin
      @fetcher.fetch_path("ftp://example/x").await
    rescue ArgumentError => e
      error = e
    end
    assert_kind_of ArgumentError, error
    assert_match(/uri scheme is invalid/, error.message)
  end

  def test_fetches_again_after_close_all_stopped_the_transport
    @fetcher.close_all
    assert_equal "rake,13.2.1\nrake,13.1.0\n",
      @fetcher.fetch_path("#{@base}/info/rake").await
  end
end

class TestGemNetNames < Test::Unit::TestCase
  # the classes and spellings the ported rubygems code reads a response
  # through, without any server in front of them

  def test_puts_the_status_classes_where_net_http_puts_them
    assert_includes Gem::Net::HTTPOK.ancestors, Gem::Net::HTTPSuccess
    assert_includes Gem::Net::HTTPFound.ancestors, Gem::Net::HTTPRedirection
    assert_includes Gem::Net::HTTPNotModified.ancestors, Gem::Net::HTTPRedirection
    assert_includes Gem::Net::HTTPNotFound.ancestors, Gem::Net::HTTPClientError
  end

  def test_builds_the_class_a_status_names_and_the_class_of_its_range_otherwise
    assert_kind_of Gem::Net::HTTPOK, Gem::Net::HTTP.response_for(200, "OK", {}, "")
    assert_kind_of Gem::Net::HTTPNotModified, Gem::Net::HTTP.response_for(304, "Not Modified", {}, "")
    assert_kind_of Gem::Net::HTTPSuccess, Gem::Net::HTTP.response_for(299, "Odd", {}, "")
    assert_kind_of Gem::Net::HTTPClientError, Gem::Net::HTTP.response_for(418, "teapot", {}, "")
  end

  def test_answers_no_body_for_a_status_that_forbids_one
    assert_nil Gem::Net::HTTP.response_for(304, "Not Modified", {}, "x").body
    assert_nil Gem::Net::HTTP.response_for(204, "No Content", {}, "x").body
    assert_equal false, Gem::Net::HTTPNotModified.body_permitted?
    assert_equal true, Gem::Net::HTTPOK.body_permitted?
  end

  def test_reads_a_header_by_any_spelling_and_joins_one_given_twice
    response = Gem::Net::HTTP.response_for(200, "OK", { "x-one" => "a" }, "")
    assert_equal "a", response["X-One"]
    assert_equal "a", response["x-one"]

    fetched = Gem::Net::HTTP.response_for(200, "OK", { "set-cookie" => "a=1, b=2" }, "")
    assert_equal "a=1, b=2", fetched["set-cookie"]
  end

  def test_keeps_the_request_classes_and_their_spellings
    request = Gem::Net::HTTP::Get.new("/info/rake")
    assert_equal "GET", request.http_method_name
    request.add_field "Accept", "text/plain"
    assert_equal "text/plain", request["accept"]
    request["X-Other"] = "value"
    assert_equal "value", request.headers["x-other"]
    assert_equal "HEAD", Gem::Net::HTTP::Head.new("/info/rake").http_method_name
  end

  def test_turns_credentials_into_an_authorization_header
    require "base64"
    request = Gem::Net::HTTP::Get.new("/auth")
    request.basic_auth "usr", "p/ss"
    assert_equal "Basic #{Base64.strict_encode64('usr:p/ss')}", request["authorization"]
  end
end
