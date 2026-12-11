# frozen_string_literal: true
# await: *await*

# The offline half of Gem::Source and its friends (the successor of
# spec/opal/gems/source_spec.rb): a specific .gem file, the current directory,
# the SourceList, and Gem::Uri's credential redaction. The reads that go over
# HTTP live in test_gems_remote_source.rb.

require "test/unit"
require "await"
require "fileutils"
require "rubygems"
require "rubygems/source"
require "rubygems/source_list"

class TestGemsSource < Test::Unit::TestCase
  def scratch(name)
    # absolute (the builders chdir before moving the built .gem, and a
    # relative directory would resolve against the changed cwd)
    dir = File.expand_path File.join("tmp", "#{name}-#{Process.pid}")
    FileUtils.mkdir_p dir
    dir
  end

  def build_tiny_gem(dir)
    FileUtils.mkdir_p File.join(dir, "lib")
    File.write File.join(dir, "lib", "tiny.rb"), "module Tiny\nend\n"
    spec = Gem::Specification.new("tiny", "0.1.0")
    spec.summary = "A tiny gem."
    spec.authors = ["Opal"]
    spec.files = ["lib/tiny.rb"]
    spec.require_paths = ["lib"]
    Dir.chdir(dir) { Gem::Package.build spec }
    spec
  end

  def test_names_itself_by_the_uri_it_fetches_from
    source = Gem::Source.new "https://rubygems.org/"

    assert_equal "rubygems.org", source.uri.host
    assert_equal "https", source.uri.scheme
    assert_equal true, source == Gem::Source.new("https://rubygems.org/")
    assert_equal false, source == Gem::Source.new("https://example.com/")
  end

  def test_escapes_a_source_uri_that_would_not_parse_as_it_stands
    source = Gem::Source.new "https://example.com/a space/"

    assert_equal "/a%20space/", source.uri.path
  end

  def test_orders_a_remote_source_against_the_ones_that_need_no_fetching
    remote = Gem::Source.new "https://rubygems.org/"

    assert_equal(-1, remote <=> Gem::Source::Installed.new)
    assert_equal 1, Gem::Source::Installed.new <=> remote
    assert_equal(-1, remote <=> Gem::Source::Local.new)
    assert_equal(-1, Gem::Source::Local.new <=> Gem::Source::Installed.new)

    # two remote sources that differ keep the order they were given in
    assert_equal 1, Gem::Source.new("https://a.example/") <=> Gem::Source.new("https://b.example/")
  end

  def test_finds_the_gem_of_a_specific_file_and_its_spec
    dir = scratch("gem_source_specific_file")
    begin
      spec = build_tiny_gem dir
      path = File.join dir, Dir.chdir(dir) { Gem::Package.build spec }

      source = Gem::Source::SpecificFile.new path
      assert_equal "tiny-0.1.0", source.spec.full_name
      assert_equal ["tiny-0.1.0"], source.load_specs(:released).await.map(&:full_name)
      assert_equal "tiny-0.1.0", source.fetch_spec(source.spec.name_tuple).await.full_name
      assert_equal File.expand_path(path), source.download(spec, nil).await
    ensure
      FileUtils.rm_rf dir
    end
  end

  def test_lists_the_gems_of_the_directory_it_is_run_in
    dir = scratch("gem_source_local")
    begin
      build_tiny_gem dir

      # Opal: the awaits below cannot sit in the block form of Dir.chdir - a
      # block that awaits is an async arrow the block form never joins - so
      # the process moves into the directory and back around the reads.
      saved = Dir.pwd
      Dir.chdir dir
      begin
        source = Gem::Source::Local.new
        assert_equal ["tiny-0.1.0"], source.load_specs(:released).await.map(&:full_name)
        assert_equal "tiny-0.1.0", source.find_gem("tiny").await.full_name
        assert_equal File.expand_path(File.join(dir, "tiny-0.1.0.gem")), source.download(Gem::Specification.new("tiny", "0.1.0"), nil).await
      ensure
        Dir.chdir saved
      end
    ensure
      FileUtils.rm_rf dir
    end
  end
end

class TestGemsSourceList < Test::Unit::TestCase
  def test_is_built_from_an_array_of_uris
    list = Gem::SourceList.from %w[https://a.example/ https://b.example/]

    assert_equal %w[https://a.example/ https://b.example/], list.to_a
    # include? answers the source it found, as upstream's does, and nil when
    # there is none
    refute_nil list.include?("https://b.example/")
    assert_nil list.include?("https://c.example/")
    assert_equal false, list.empty?
  end

  def test_answers_true_when_compared_to_the_array_of_its_uris
    list = Gem::SourceList.from %w[https://a.example/ https://b.example/]

    assert_equal true, list == list.to_a
  end

  def test_keeps_a_source_only_once_and_prepends_on_request
    list = Gem::SourceList.new
    list << "https://a.example/"
    list << "https://a.example/"
    assert_equal ["https://a.example/"], list.to_a

    list.append "https://b.example/"
    list.prepend "https://b.example/"
    assert_equal %w[https://b.example/ https://a.example/], list.to_a

    list.delete "https://b.example/"
    assert_equal ["https://a.example/"], list.to_a
  end

  def test_holds_the_sources_that_are_not_remote
    list = Gem::SourceList.new
    list << Gem::Source::Installed.new
    assert_equal 1, list.sources.size
    assert_equal Gem::Source::Installed, list.first.class
  end
end

class TestGemsUri < Test::Unit::TestCase
  def test_parses_a_source_uri
    assert_equal "rubygems.org", Gem::Uri.parse!("https://rubygems.org/").host
    assert_equal String, Gem::Uri.parse("https://example.com:badport/").class
  end

  def test_hides_the_credentials_of_a_source_uri
    uri = Gem::Uri.new "https://user:secret@example.com/path"

    assert_equal "https://user:REDACTED@example.com/path", uri.redacted.to_s
    assert_equal "https://user:REDACTED@example.com/path",
      Gem::Uri.redact("https://user:secret@example.com/path").to_s
    assert_equal "failed: https://user:REDACTED@example.com/path",
      uri.redact_credentials_from("failed: https://user:secret@example.com/path")
  end
end
