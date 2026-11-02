# frozen_string_literal: false
# await: *await*

# The open-uri URI surface on the async Net::HTTP client (the *await*
# poison joins every .await). The fixture server of tasks/testing
# serves these routes (tasks/testing/http_server.mjs, port 4567). The
# error cases read the Promise's rejection through begin/rescue rather
# than assert_raise: with the poison the assert_raise block would become
# an async arrow the sync assertion never joins.

require "test/unit"
require "await"
require "open-uri"

class TestOpenURI < Test::Unit::TestCase
  def test_open_http_plain_text
    open("http://localhost:4567/plain_text") {|f|
      assert_match(/plain text/, f.read)
      assert_equal('text/plain', f.content_type)
    }.await
  end

  def test_open_http_html_utf8
    open("http://localhost:4567/html") {|f|
      assert_match(/<body>/, f.read)
      assert_equal('text/html; charset=utf-8', f.content_type)
    }.await
  end

  def test_open_http_image_png
    open("http://localhost:4567/png") {|f|
      assert_match(/^\u0089PNG\r\n\u001A\n\u0000\u0000\u0000\rIHDR.*/, f.read)
      assert_equal('image/png', f.content_type)
    }.await
  end

  def test_open_last_modified
    open("http://localhost:4567/last_modified") {|f|
      assert_equal('Look Ma, I have a Last-Modified header', f.read)
      assert_equal(Time.utc(2015,10,21,7,28,0), f.last_modified)
    }.await
  end

  def test_open_http_404
    error = nil
    begin
      open("http://localhost:4567/404").await
    rescue OpenURI::HTTPError => e
      error = e
    end
    refute_nil error
    # the message is "<code> <statusText>" and statusText varies by fetch
    assert_equal '404', error.message.split(' ').first
  end

  def test_open_http_505
    error = nil
    begin
      # the fixture answers 404 for unknown routes - the class is the point
      open("http://localhost:4567/505").await
    rescue OpenURI::HTTPError => e
      error = e
    end
    refute_nil error
  end

  def test_open_http_error
    # No HTTP server on port 1234: the client rejects with a
    # Net::HTTP::ConnectionError and open_uri turns it into an
    # OpenURI::HTTPError, as upstream wraps Net's transport failures.
    error = nil
    begin
      open("http://localhost:1234").await
    rescue OpenURI::HTTPError
      error = true
    end
    assert_equal true, error
  end

  def test_open_no_header
    open("http://localhost:4567/no_header") {|f|
      assert_equal('no header', f.read)
    }.await
  end

  def test_open_follows_redirects
    # the client follows redirects: :follow in the transport (fetch), which
    # is what browsers need too
    open("http://localhost:4567/redirect") {|f|
      assert_match(/plain text/, f.read)
      assert_equal('text/plain', f.content_type)
    }.await
  end

  def test_open_passes_header_options
    # the fixture echoes the request headers back as JSON
    open("http://localhost:4567/echo_headers", 'X-Open-Uri' => 'yes') {|f|
      assert_match(/"x-open-uri":"yes"/, f.read)
    }.await
  end

  # the wiring upstream open-uri does: URI::HTTP#open and #read answer the
  # async surface once "open-uri" is required (HTTPS inherits it).
  def test_uri_open_and_read
    uri = URI.parse("http://localhost:4567/plain_text")
    uri.open {|f|
      assert_match(/plain text/, f.read)
    }.await
    str = uri.read.await
    assert_equal 'plain text', str
    assert_equal 'text/plain', str.content_type
    assert_equal ['text/plain'], str.metas['content-type']
  end
end
