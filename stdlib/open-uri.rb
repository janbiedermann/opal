# frozen_string_literal: true
# backtick_javascript: true
# await: __await__

# Copied from https://raw.githubusercontent.com/ruby/ruby/373babeaac8c3e663e1ded74a9f06ac94a671ed9/lib/open-uri.rb
#
# Opal (async pass): the transport half of upstream (the Net::HTTP fetch,
# the redirect loop and the Tempfile/StringIO buffering of the response) is
# replaced by Net::HTTP::Client with redirects: :follow, so the whole
# URI-facing surface is async. The Promise reads as a value in await-capable
# files (docs/async.md) and travels as a PromiseV2 elsewhere:
#
#   open("http://example.com/x") {|io| io.read }.await  # => the block's value
#   open("http://example.com/x").await                 # => the Meta IO
#   URI.parse(url).read.await                          # => the Meta string
#
# Kernel#open keeps its synchronous shape for file names: only a URI
# answers a Promise (the one from OpenURI.open_uri). The XMLHttpRequest
# emulation this port carried for node - one node subprocess per request -
# is gone with the client's platform seam (Opal.platform.http_request).

require 'stringio'
require 'uri'
require 'net/http'

module Kernel
  private
  alias open_uri_original_open open # :nodoc:
  class << self
    alias open_uri_original_open open # :nodoc:
  end

  # Allows the opening of various resources including URIs.
  #
  # If the first argument responds to the 'open' method, 'open' is called on
  # it with the rest of the arguments.
  #
  # If the first argument is a string that begins with xxx://, it is parsed by
  # URI.parse.  If the parsed object responds to the 'open' method,
  # 'open' is called on it with the rest of the arguments.
  #
  # Otherwise, the original Kernel#open is called.
  #
  # OpenURI::OpenRead#open provides URI::HTTP#open, URI::HTTPS#open and
  # URI::FTP#open, Kernel#open.
  #
  # We can accept URIs and strings that begin with http://, https:// and
  # ftp://. In these cases, the opened file object is extended by OpenURI::Meta.
  def open(name, *rest, &block) # :doc:
    if name.respond_to?(:to_str) && %r{\A[A-Za-z][A-Za-z0-9+\-\.]*://} =~ name
      # Opal (async pass): open_uri joins the async client and answers a
      # PromiseV2 of the IO (and joins an awaiting block); this wrapper
      # stays a sync frame, so the file branch below is untouched.
      OpenURI.open_uri(name, *rest, &block)
    else
      open_uri_original_open(name, *rest, &block)
    end
  end
  module_function :open
end

# OpenURI is an easy-to-use wrapper for Net::HTTP, Net::HTTPS and Net::FTP.
#
# == Example
#
# It is possible to open an http, https or ftp URL as though it were a file:
#
#   open("http://www.ruby-lang.org/") {|f|
#     f.each_line {|line| p line}
#   }
#
# The opened file has several getter methods for its meta-information, as
# follows, since it is extended by OpenURI::Meta.
#
#   open("http://www.ruby-lang.org/en") {|f|
#     f.each_line {|line| p line}
#     p f.base_uri         # <URI::HTTP:0x40e6ef2 URL:http://www.ruby-lang.org/en/>
#     p f.content_type     # "text/html"
#     p f.charset          # "iso-8859-1"
#     p f.content_encoding # []
#     p f.last_modified    # Thu Dec 05 02:45:02 UTC 2002
#   }
#
# Additional header fields can be specified by an optional hash argument.
#
#   open("http://www.ruby-lang.org/en/",
#     "User-Agent" => "Ruby/#{RUBY_VERSION}",
#     "From" => "foo@bar.invalid",
#     "Referer" => "http://www.ruby-lang.org/") {|f|
#     # ...
#   }
#
# The environment variables such as http_proxy, https_proxy and ftp_proxy
# are in effect by default. Here we disable proxy:
#
#   open("http://www.ruby-lang.org/en/", :proxy => nil) {|f|
#     # ...
#   }
#
# See OpenURI::OpenRead.open and Kernel#open for more on available options.
#
# URI objects can be opened in a similar way.
#
#   uri = URI.parse("http://www.ruby-lang.org/en/")
#   uri.open {|f|
#     # ...
#   }
#
# URI objects can be read directly. The returned string is also extended by
# OpenURI::Meta.
#
#   str = uri.read
#   p str.base_uri
#
# Author:: Tanaka Akira <akr@m17n.org>

module OpenURI

  def self.open_uri(name, *rest, &block) # :nodoc:
    # Opal (async pass): open_loop joins the async Net::HTTP::Client, so this
    # body is an async frame: it answers a PromiseV2, and a block handed to
    # it may await too (the yield joins the block's Promise). Kernel#open
    # hands that Promise to the caller for a URI; the file branch of
    # Kernel#open stays synchronous.
    options = rest.last.is_a?(Hash) ? rest.pop : {}
    io = open_loop(name, options).__await__
    io.rewind
    if block
      begin
        yield(io).__await__
      ensure
        close_io(io)
      end
    else
      io
    end
  end

  def self.close_io(io)
    if io.respond_to? :close!
      io.close! # Tempfile
    else
      io.close unless io.closed?
    end
  end

  # A Hash option is either a request header or one of upstream's own
  # switches; Symbol == String in Opal, so the switches are named here
  # (the client follows redirects itself, proxies come from the
  # environment, and there is no progress reporter to feed).
  NON_HEADER_OPTIONS = %w[mode perm progress redirect proxy].freeze

  def self.open_loop(uri, options) # :nodoc:
    headers = {}
    options.each do |name, value|
      next if NON_HEADER_OPTIONS.include?(name.to_s)
      headers[name.to_s] = value.to_s unless value.nil?
    end
    # redirects: :follow because fetch's :manual is opaque in browsers -
    # upstream's redirect loop lives in the transport here.
    begin
      response = Net::HTTP::Client.get(uri.to_s,
        headers: headers.empty? ? nil : headers, redirects: :follow).__await__
    rescue Net::HTTP::Error => e
      # upstream turns the transport's Net/Socket failures into HTTPError too.
      raise OpenURI::HTTPError.new(e.message, nil)
    end
    unless Net::HTTPSuccess === response
      raise OpenURI::HTTPError.new("#{response.code} #{response.message}", response)
    end
    build_response(response, uri)
  end

  def self.build_response(response, uri)
    buf = Buffer.new
    body = response.body
    buf << body if body
    io = buf.io
    io.status = "#{response.code} #{response.message}"
    # base_uri is the requested URI: fetch resolves redirects: :follow inside
    # the transport and does not report the final URL through the seam, so
    # the base that upstream moves with each hop cannot be rebuilt here.
    io.base_uri = uri.is_a?(URI::Generic) ? uri : URI.parse(uri.to_s)
    response.headers.each do |name, value|
      io.meta_add_field(name, value)
    end
    io
  end

  class HTTPError < StandardError
    def initialize(message, io)
      super(message, io)
      @io = io
    end
    attr_reader :io
  end

  class Buffer # :nodoc: all
    def initialize
      @io = StringIO.new
      @io.binmode
      @size = 0
    end
    attr_reader :size

    def <<(str)
      @io << str
      @size += str.length
    end

    def io
      Meta.init @io unless Meta === @io
      @io
    end
  end

  # Mixin for holding meta-information.
  module Meta
    def Meta.init(obj, src=nil) # :nodoc:
      obj.extend Meta
      obj.instance_eval {
        @base_uri = nil
        @meta = {} # name to string.  legacy.
        @metas = {} # name to array of strings.
      }
      if src
        obj.status = src.status
        obj.base_uri = src.base_uri
        src.metas.each {|name, values|
          obj.meta_add_field2(name, values)
        }
      end
    end

    # returns an Array that consists of status code and message.
    attr_accessor :status

    # returns a URI that is the base of relative URIs in the data.
    # It may differ from the URI supplied by a user due to redirection.
    attr_accessor :base_uri

    # returns a Hash that represents header fields.
    # The Hash keys are downcased for canonicalization.
    # The Hash values are a field body.
    # If there are multiple field with same field name,
    # the field values are concatenated with a comma.
    attr_reader :meta

    # returns a Hash that represents header fields.
    # The Hash keys are downcased for canonicalization.
    # The Hash value are an array of field values.
    attr_reader :metas

    def meta_setup_encoding # :nodoc:
      charset = self.charset
      enc = find_encoding(charset)
      set_encoding(enc)
    end

    def set_encoding(enc)
      if self.respond_to? :force_encoding
        self.force_encoding(enc)
      elsif self.respond_to? :string
        self.string.force_encoding(enc)
      else # Tempfile
        self.set_encoding enc
      end
    end

    def find_encoding(charset)
      enc = nil
      if charset
        begin
          enc = Encoding.find(charset)
        rescue ArgumentError
        end
      end
      enc = Encoding::ASCII_8BIT unless enc
      enc
    end

    def meta_add_field2(name, values) # :nodoc:
      name = name.downcase
      @metas[name] = values
      @meta[name] = values.join(', ')
      meta_setup_encoding if name == 'content-type'
    end

    def meta_add_field(name, value) # :nodoc:
      meta_add_field2(name, [value])
    end

    def last_modified
      if (vs = @metas['last-modified'])
        Time.at(`Date.parse(#{vs.join(', ')}) / 1000`).utc
      else
        nil
      end
    end

    def content_type_parse # :nodoc:
      content_type = @metas['content-type']
      # FIXME Extract type, subtype and parameters
      content_type.join(', ')
    end

    # returns a charset parameter in Content-Type field.
    # It is downcased for canonicalization.
    #
    # If charset parameter is not given but a block is given,
    # the block is called and its result is returned.
    # It can be used to guess charset.
    #
    # If charset parameter and block is not given,
    # nil is returned except text type in HTTP.
    # In that case, "iso-8859-1" is returned as defined by RFC2616 3.7.1.
    def charset
      type = content_type_parse
      if type && %r{\Atext/} =~ type && @base_uri && /\Ahttp\z/i =~ @base_uri.scheme
        'iso-8859-1' # RFC2616 3.7.1
      else
        nil
      end
    end

    # returns "type/subtype" which is MIME Content-Type.
    # It is downcased for canonicalization.
    # Content-Type parameters are stripped.
    def content_type
      type = content_type_parse
      type || 'application/octet-stream'
    end
  end

  # Mixin for HTTP and FTP URIs.
  module OpenRead
    # OpenURI::OpenRead#open provides `open' for URI::HTTP and URI::FTP.
    #
    # OpenURI::OpenRead#open takes optional 3 arguments as:
    #
    #   OpenURI::OpenRead#open([mode [, perm]] [, options]) [{|io| ... }]
    #
    # OpenURI::OpenRead#open returns an IO-like object if block is not given.
    # Otherwise it yields the IO object and return the value of the block.
    # The IO object is extended with OpenURI::Meta.
    #
    # +mode+ and +perm+ are the same as Kernel#open.
    #
    # However, +mode+ must be read mode because OpenURI::OpenRead#open doesn't
    # support write mode (yet).
    # Also +perm+ is ignored because it is meaningful only for file creation.
    #
    def open(*rest, &block)
      OpenURI.open_uri(self, *rest, &block)
    end

    # OpenURI::OpenRead#read([options]) reads a content referenced by self and
    # returns the content as string.
    # The string is extended with OpenURI::Meta.
    # The argument +options+ is same as OpenURI::OpenRead#open.
    def read(options={})
      # Opal (async pass): #open answers the open_uri Promise; __await__
      # joins it, so read answers a Promise of the Meta string too.
      self.open(options) {|f|
        str = f.read
        Meta.init str, f
        str
      }.__await__
    end
  end

  # Upstream open-uri wires OpenRead into URI::HTTP and URI::HTTPS (and
  # URI::FTP, which this stdlib does not ship); requiring "open-uri" wires
  # them here the same way. #open answers the open_uri Promise and #read a
  # Promise of the string.
  URI::HTTP.include OpenURI::OpenRead
end
