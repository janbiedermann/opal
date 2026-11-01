# frozen_string_literal: true
# await: *await*

# The async Net::HTTP::Client over the platform seam, against the fixture
# server of tasks/testing/http_server.mjs (port 4567, CORS-enabled), so the
# file runs on nodejs, chrome and firefox alike. The redirect-:manual case
# is node-only: fetch in a browser answers an opaque redirect (status 0, no
# headers) for a cross-origin request it did not allow to be read.

require "test/unit"
require "await"
require "json"
require "corelib/array/pack"
require "net/http"

class TestNetHttpClient < Test::Unit::TestCase
  BASE = "http://localhost:4567"

  def test_available
    assert Net::HTTP::Client.available?
  end

  def test_get_plain_text
    response = Net::HTTP::Client.get("#{BASE}/plain_text").await
    assert_equal Net::HTTPOK, response.class
    assert_equal "200", response.code
    assert_equal "plain text", response.body
    assert_equal "plain text", response.value
  end

  def test_head
    response = Net::HTTP::Client.head("#{BASE}/plain_text").await
    assert_equal Net::HTTPOK, response.class
    assert_equal "200", response.code
    assert_equal "", response.body
  end

  def test_status_classes
    assert_equal Net::HTTPNotFound, Net::HTTP::Client.get("#{BASE}/404").await.class
    assert_equal Net::HTTPInternalServerError, Net::HTTP::Client.get("#{BASE}/500").await.class
  end

  def test_forbidden_body_status_answers_nil
    response = Net::HTTP::Client.get("#{BASE}/204").await
    assert_equal Net::HTTPNoContent, response.class
    assert_equal false, response.class.body_permitted?
    assert_nil response.body
  end

  def test_headers_are_lower_cased_and_folded
    response = Net::HTTP::Client.get("#{BASE}/multi").await
    assert_equal "first, second", response["x-multi"]
    assert_equal "first, second", response["X-MULTI"]
    assert_equal "text/plain", response["content-type"]
    assert_equal 200, response.code.to_i
  end

  def test_binary_body_is_one_character_per_byte
    response = Net::HTTP::Client.get("#{BASE}/bytes").await
    # the fixture answers 0x00..0xFF, leading NUL included: get_string's
    # leading-NUL strip and a TextDecoder("latin1") (windows-1252) both
    # break on this
    assert_equal (0..255).to_a, response.body.bytes
    assert_equal ::Encoding::BINARY, response.body.encoding
  end

  def test_post_binary_body_round_trips
    body = (0..255).to_a.pack("C*")
    response = Net::HTTP::Client.post("#{BASE}/echo_raw", body).await
    assert_equal (0..255).to_a, response.body.bytes
  end

  def test_post_text_body_round_trips
    response = Net::HTTP::Client.post("#{BASE}/echo_raw", "hello").await
    assert_equal "hello", response.body
  end

  def test_request_headers_travel
    request = Net::HTTP::Get.new("#{BASE}/echo_headers")
    request.basic_auth("user", "pass")
    request["X-Test"] = "a test header"
    response = Net::HTTP::Client
      .request(method: request.http_method_name, url: request.path, headers: request.headers)
      .await
    echoed = JSON.parse(response.body)
    assert_equal "Basic dXNlcjpwYXNz", echoed["authorization"]
    assert_equal "a test header", echoed["x-test"]
  end

  def test_timeout_raises_timeout_error
    error = nil
    begin
      Net::HTTP::Client.get("#{BASE}/slow", timeout: 100).await
    rescue Net::HTTP::TimeoutError => e
      error = e
    end
    assert_kind_of Net::HTTP::TimeoutError, error
    assert_match(/timed out/, error.message)
  end

  def test_instance_default_timeout
    client = Net::HTTP::Client.new(timeout: 100)
    error = nil
    begin
      client.get("#{BASE}/slow").await
    rescue Net::HTTP::TimeoutError => e
      error = e
    end
    assert_kind_of Net::HTTP::TimeoutError, error
  end

  def test_connection_error_on_a_dead_port
    error = nil
    begin
      # nothing can listen on port 1
      Net::HTTP::Client.get("http://localhost:1/plain_text").await
    rescue Net::HTTP::ConnectionError => e
      error = e
    end
    assert_kind_of Net::HTTP::ConnectionError, error
  end

  def test_redirects_are_not_followed_by_default
    skip "browsers answer an opaque redirect for redirects: manual" unless OPAL_PLATFORM == "node"
    response = Net::HTTP::Client.get("#{BASE}/redirect").await
    assert_equal Net::HTTPFound, response.class
    assert_equal "/plain_text", response["location"]
  end

  def test_redirects_follow_when_asked
    response = Net::HTTP::Client.get("#{BASE}/redirect", redirects: :follow).await
    assert_equal Net::HTTPOK, response.class
    assert_equal "plain text", response.body
  end

  def test_fetch_all_answers_the_responses_in_order
    responses = Net::HTTP::Client.fetch_all([
      { url: "#{BASE}/plain_text" },
      { url: "#{BASE}/", method: "GET" },
      { url: "#{BASE}/204" },
    ]).await
    assert_equal [Net::HTTPOK, Net::HTTPOK, Net::HTTPNoContent], responses.map(&:class)
    assert_equal ["plain text", "Ready!", nil], responses.map(&:body)
  end

  def test_value_raises_for_a_failed_status
    response = Net::HTTP::Client.get("#{BASE}/404").await
    error = nil
    begin
      response.value
    rescue RuntimeError => e
      error = e
    end
    assert_kind_of RuntimeError, error
    assert_match(/404/, error.message)
  end

  def test_close_is_a_no_op
    client = Net::HTTP::Client.new
    assert_nil client.close
    assert_nil Net::HTTP::Client.close
    # and the client still fetches afterwards
    response = Net::HTTP::Client.get("#{BASE}/plain_text").await
    assert_equal "plain text", response.body
  end

  def test_error_hierarchy
    assert_operator Net::HTTP::ConnectionError, :<, Net::HTTP::Error
    assert_operator Net::HTTP::TimeoutError, :<, Net::HTTP::Error
  end
end
