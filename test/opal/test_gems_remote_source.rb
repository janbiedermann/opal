# frozen_string_literal: true
# await: *await*

# The remote half of Gem::Source: the resolver set it picks for a server, the
# two index formats it reads, the marshalled spec dump it fetches for one gem,
# and the .gem it downloads (the successor of spec/opal/gems/remote_source
# _spec.rb). The fixture server is the in-process one of
# test/gems_http_fixture.rb; the bodies of the index files are built here, so
# the test says what a real server would put on the wire.

require "test/unit"
require "await"
require "corelib/marshal"
require "digest"
require "fileutils"
require "rubygems"
require "rubygems/remote_fetcher"
require "rubygems/resolver"
require "rubygems/source"
require "rubygems/dependency_installer"
require "gems_http_fixture"

class TestGemsRemoteSource < Test::Unit::TestCase
  def setup
    skip "this platform has no HTTP server" unless Net::HTTP::Server.supported?

    @dir = scratch("gems_remote_source")

    info_helper = "1.0.0 \n1.1.0 helper_dep:~> 1.0\n1.2.0.pre.1 \n"
    info_other = "0.1-java\n"
    versions = format(
      "helper 1.0.0,1.1.0,1.2.0.pre.1 %s\nother 0.1-java %s\n",
      Digest::MD5.hexdigest(info_helper), Digest::MD5.hexdigest(info_other)
    )

    # a marshal index carries the version and the platform as objects, the way
    # `gem generate_index` dumps them, not as their strings
    specs_gz = Gem::Util.gzip Marshal.dump([
      ["helper", Gem::Version.new("1.0.0"), Gem::Platform::RUBY],
      ["helper", Gem::Version.new("1.1.0"), Gem::Platform::RUBY],
      ["other", Gem::Version.new("0.1"), Gem::Platform.new("java")],
    ])
    latest_gz = Gem::Util.gzip Marshal.dump([
      ["helper", Gem::Version.new("1.1.0"), Gem::Platform::RUBY],
      ["other", Gem::Version.new("0.1"), Gem::Platform.new("java")],
    ])
    prerelease_gz = Gem::Util.gzip Marshal.dump([["helper", Gem::Version.new("1.2.0.pre.1"), Gem::Platform::RUBY]])

    # a .gem built here, for the source the install test reads: the installer
    # has to unpack a package it downloaded, so the bytes have to be a real gem
    info_tiny = "0.1.0 \n"
    build_dir = File.join @dir, "remote_build_dir"
    FileUtils.mkdir_p File.join(build_dir, "lib")
    File.write File.join(build_dir, "lib", "tiny.rb"), "module Tiny\nend\n"
    tiny = Gem::Specification.new "tiny", "0.1.0"
    tiny.summary = "the tiny gem"
    tiny.authors = ["Opal"]
    tiny.files = ["lib/tiny.rb"]
    tiny.require_paths = ["lib"]
    Dir.chdir build_dir do
      @tiny_built = Gem::Package.build(tiny)
    end
    tiny_bytes = File.binread File.join(build_dir, @tiny_built)

    # written by CRuby: Opal dumps an object with its ivars where CRuby writes a
    # user-defined body, and the quick index only ever carries the latter
    spec_rz = File.binread "./spec/opal/gems/fixtures/helper-1.0.0.gemspec.rz"
    @gem_bytes = File.binread "./spec/opal/gems/fixtures/cruby-tiny-0.1.0.gem"

    routes = {
      "/ci/names" => { body: "helper\nother\n", etag: '"names-1"' },
      "/ci/versions" => { body: versions, etag: '"versions-1"' },
      "/ci/info/helper" => { body: info_helper, etag: '"info-1"' },
      "/ci/info/other" => { body: info_other },
      # the marshal index source has no versions file, which is what sends the
      # resolver set back to the marshal format
      "/marshal/versions" => { body: "no compact index here", status: 404 },
      "/marshal/specs.4.8.gz" => { body: specs_gz, type: "application/octet-stream" },
      "/marshal/latest_specs.4.8.gz" => { body: latest_gz, type: "application/octet-stream" },
      "/marshal/prerelease_specs.4.8.gz" => { body: prerelease_gz, type: "application/octet-stream" },
      "/marshal/quick/Marshal.4.8/helper-1.0.0.gemspec.rz" => {
        body: spec_rz, type: "application/octet-stream",
      },
      "/gems/cruby-tiny-0.1.0.gem" => { body: @gem_bytes, type: "application/octet-stream" },
      # the compact index the install test reads: one gem, with the .gem to
      # download under the path the source builds from its name tuple
      "/ciinstall/names" => { body: "tiny\n" },
      "/ciinstall/versions" => { body: "tiny 0.1.0 #{Digest::MD5.hexdigest(info_tiny)}\n" },
      "/ciinstall/info/tiny" => { body: info_tiny },
      "/ciinstall/gems/tiny-0.1.0.gem" => { body: tiny_bytes, type: "application/octet-stream" },
    }

    GemsHTTPFixture.start(routes).await
    @base = GemsHTTPFixture.base

    # the cache of a remote source lives under Gem.spec_cache_dir, which is the
    # developer's own until a test says otherwise
    @saved_paths = Gem.paths
    Gem.paths = Gem::PathSupport.new(
      "GEM_HOME" => File.join(@dir, "home"), "GEM_PATH" => File.join(@dir, "home"),
      "GEM_SPEC_CACHE" => File.join(@dir, "specs")
    )
  end

  def teardown
    GemsHTTPFixture.stop
    Gem.loaded_specs.clear
    Gem.paths = @saved_paths
    Gem::Specification.reset
    FileUtils.rm_rf @dir
  end

  def scratch(name)
    # absolute: the builders chdir into a source directory before moving the
    # built .gem, and a relative directory would then resolve against the
    # changed cwd
    dir = File.expand_path File.join("tmp", "#{name}-#{Process.pid}")
    FileUtils.mkdir_p dir
    dir
  end

  def tuples(source, type)
    source.load_specs(type).await.map {|tuple| [tuple.name, tuple.version.to_s, tuple.platform.to_s] }
  end

  def test_reads_a_server_that_publishes_a_compact_index_through_the_api_set
    set = Gem::Source.new("#{@base}/ci/").dependency_resolver_set.await

    assert_equal Gem::Resolver::APISet, set.class
    assert_equal "#{@base}/ci/info/", set.dep_uri.to_s
    assert_equal "#{@base}/ci/", set.uri.to_s
  end

  def test_reads_a_server_that_does_not_through_the_marshal_index_set
    assert_equal Gem::Resolver::IndexSet,
      Gem::Source.new("#{@base}/marshal/").dependency_resolver_set.await.class
  end

  def test_puts_the_trailing_slash_back_on_a_source_uri_that_has_none
    # Gem::Source#enforce_trailing_slash merges "/" onto the path, and a source
    # given as host plus one path segment arrives with no trailing slash. The
    # merge is what the ported RFC 3986 pattern used to refuse, see
    # spec/opal/stdlib/uri/parse_relative_ref_spec.rb.
    source = Gem::Source.new "#{@base}/ci"

    assert_equal Gem::Resolver::APISet, source.dependency_resolver_set.await.class
    assert_equal [
      ["helper", "1.0.0", "ruby"], ["helper", "1.1.0", "ruby"], ["other", "0.1", "java"],
    ], tuples(source, :released).await
  end

  def test_lists_the_gems_of_the_compact_index_by_kind
    source = Gem::Source.new "#{@base}/ci/"

    assert_equal [
      ["helper", "1.0.0", "ruby"], ["helper", "1.1.0", "ruby"], ["other", "0.1", "java"],
    ], tuples(source, :released).await
    assert_equal [["helper", "1.2.0.pre.1", "ruby"]], tuples(source, :prerelease).await
    assert_equal [["helper", "1.1.0", "ruby"], ["other", "0.1", "java"]], tuples(source, :latest).await
  end

  def test_lists_the_gems_of_the_marshal_index_by_kind
    source = Gem::Source.new "#{@base}/marshal/"

    assert_equal [
      ["helper", "1.0.0", "ruby"], ["helper", "1.1.0", "ruby"], ["other", "0.1", "java"],
    ], tuples(source, :released).await
    assert_equal [["helper", "1.2.0.pre.1", "ruby"]], tuples(source, :prerelease).await
    assert_equal [["helper", "1.1.0", "ruby"], ["other", "0.1", "java"]], tuples(source, :latest).await
  end

  def test_fetches_the_specification_of_one_gem_from_the_marshal_quick_index
    spec = Gem::Source.new("#{@base}/marshal/")
      .fetch_spec(Gem::NameTuple.new("helper", "1.0.0")).await

    assert_equal Gem::Specification, spec.class
    assert_equal "helper", spec.name
    assert_equal "1.0.0", spec.version.to_s
    assert_equal "the helper gem", spec.summary
    # the CRuby payload carries a created_at Time, which the marshal reader here
    # decodes from the two packed words CRuby writes
    assert_kind_of Time, spec.date
  end

  def test_answers_a_specification_from_the_compact_index_without_fetching_its_gemspec
    set = Gem::Source.new("#{@base}/ci/").dependency_resolver_set.await
    request = Gem::Resolver::DependencyRequest.new Gem::Dependency.new("helper", "~> 1.0"), nil
    found = set.find_all(request).await

    pairs = []
    i = 0
    while i < found.length
      pairs << [found[i].class.name, found[i].version.to_s]
      i += 1
    end
    assert_equal [
      ["Gem::Resolver::APISpecification", "1.0.0"],
      ["Gem::Resolver::APISpecification", "1.1.0"],
    ], pairs

    spec = found.last.spec.await
    assert_equal "helper", spec.name
    assert_equal "1.1.0", spec.version.to_s
    assert_equal [["helper_dep", "~> 1.0"]], spec.dependencies.map {|d| [d.name, d.requirement.to_s] }
    assert_equal true, found.last.installable_platform?.await
  end

  def test_fetches_a_name_tuple_the_compact_index_lists_and_its_content_address
    set = Gem::Source.new("#{@base}/ci/").dependency_resolver_set.await
    request = Gem::Resolver::DependencyRequest.new Gem::Dependency.new("other", ">= 0"), nil
    api = set.find_all(request).await.first

    assert_equal "0.1", api.version.to_s
    assert_equal "java", api.platform.to_s
    assert_equal "java", api.spec.await.platform.to_s
  end

  def test_downloads_the_gem_a_source_lists_into_a_directory
    dir = File.join @dir, "download"
    FileUtils.mkdir_p dir
    spec = Gem::Specification.new "cruby-tiny", "0.1.0"
    spec.summary = "A tiny gem."
    spec.authors = ["Opal"]

    Gem::Source.new("#{@base}/").download(spec, dir).await

    path = File.join dir, "cache", "cruby-tiny-0.1.0.gem"
    assert File.exist?(path)
    assert_equal @gem_bytes.bytesize, File.size(path)
  end

  def test_refuses_to_list_a_source_that_answers_nothing
    error = nil
    begin
      Gem::Source.new("#{@base}/nowhere/").load_specs(:released).await
    rescue Gem::RemoteFetcher::FetchError => e
      error = e
    end
    assert_kind_of Gem::RemoteFetcher::FetchError, error
    assert_match(/Bad response/, error.message)
  end

  def test_installs_the_gem_its_index_offers_down_to_the_files_on_disk
    # the whole M5 path in one go: the compact index answers for the gem, the
    # .gem is downloaded into the cache of the gem home, and the install unpacks
    # the package there. The compact index is the set that needs no second
    # fetch: its information line carries the dependencies and the requirements,
    # so no quick index is asked for. Everything stays on the fixture's port.
    home = File.join @dir, "remote_install_home"
    saved_home, saved_path = ENV["GEM_HOME"], ENV["GEM_PATH"]
    saved_sources = Gem.sources.to_a
    ENV["GEM_HOME"] = home
    ENV["GEM_PATH"] = home
    Gem.sources = ["#{@base}/ciinstall/"]

    begin
      installed = Gem::DependencyInstaller.new(domain: :remote, install_dir: home).install("tiny").await
      assert_equal ["tiny-0.1.0"], installed.map(&:full_name)

      assert File.exist?(File.join(home, "specifications", "tiny-0.1.0.gemspec"))
      assert File.exist?(File.join(home, "gems", "tiny-0.1.0", "lib", "tiny.rb"))
      # the downloaded .gem stays in the cache of the home it was installed into
      assert File.exist?(File.join(home, "cache", "tiny-0.1.0.gem"))
    ensure
      Gem.sources = saved_sources
      ENV["GEM_HOME"], ENV["GEM_PATH"] = saved_home, saved_path
      Gem.clear_paths
      Gem::Specification.reset
      FileUtils.rm_rf home
    end
  end
end
