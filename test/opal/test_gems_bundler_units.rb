# frozen_string_literal: true
# await: *await*

# The async-facing units of the bundler port: the successors of the examples
# removed from spec/opal/gems/bundler_{installer,remote,definition,matching,
# resolver,settings,sources}_spec.rb. Every example here reads a method whose
# body joins the async fetcher or resolver and therefore answers a Promise;
# MSpec cannot join one, minitest's runner chains them (the *await* poison
# turns every .await into a real JS await, which makes the example method
# async and the runner awaits it).

require "test/unit"
require "await"
require "fileutils"
require "rubygems"
require "bundler"
require "bundler/fetcher"

class TestGemsBundlerInstall < Test::Unit::TestCase
  # (bundler_installer_spec.rb) the process lock around the install loop.
  def test_process_lock_runs_the_block_and_removes_the_lock_file
    dir = File.expand_path File.join("tmp", "bundler_process_lock-#{Process.pid}")
    FileUtils.mkdir_p dir
    Dir.chdir dir do
      inside = nil
      answer = Bundler::ProcessLock.lock(Dir.pwd) do
        inside = File.exist?("bundler.lock")
        :done
      end.await
      assert_equal true, inside
      assert_equal :done, answer
      assert_equal false, File.exist?("bundler.lock")
    end
  ensure
    FileUtils.rm_rf dir
  end
end

class TestGemsBundlerRemoteFetch < Test::Unit::TestCase
  # (bundler_remote_spec.rb) Retry's loop joins async blocks (its run awaits
  # the block's Promise and re-raises the last attempt's error through the
  # attempt's own Promise).
  def test_retry_retries_a_flaky_block
    runs = 0
    result = Bundler::Retry.new("spec retry", [], 2, base_delay: 0).attempts do
      runs += 1
      raise "flaky" if runs < 2
      "ok"
    end.await
    assert_equal "ok", result
    assert_equal 2, runs
  end

  def test_retry_raises_the_last_error_when_it_never_succeeds
    runs = 0
    error = nil
    begin
      Bundler::Retry.new("spec retry", [], 1, base_delay: 0).attempts do
        runs += 1
        raise "down"
      end.await
    rescue RuntimeError => e
      error = e
    end
    refute_nil error
    assert_equal 2, runs
  end
end

class TestGemsBundlerDefinition < Test::Unit::TestCase
  def bundle_dir
    @bundle_dir ||= begin
      dir = File.expand_path File.join("tmp", "bundler_definition-#{Process.pid}")
      FileUtils.mkdir_p dir
      Dir.chdir(dir) do
        File.write("Gemfile", <<~GEMFILE)
          source "https://rubygems.org"

          gem "hello", "~> 1.0"
          gem "world", path: "vendor/world"
        GEMFILE
        FileUtils.mkdir_p("vendor/world")
        File.write("vendor/world/world.gemspec", <<~GEMSPEC)
          Gem::Specification.new do |s|
            s.name = "world"
            s.version = "0.3"
            s.summary = "local world"
            s.authors = ["t"]
          end
        GEMSPEC
        File.write("Gemfile.lock", <<~LOCK)
          PATH
            remote: vendor/world
            specs:
              world (0.3)

          GEM
            remote: https://rubygems.org/
            specs:
              hello (1.0.0)

          PLATFORMS
            ruby

          DEPENDENCIES
            hello (~> 1.0)
            world!

          BUNDLED WITH
             4.1.0
        LOCK
      end
      dir
    end
  end

  def build_definition(unlock)
    Dir.chdir(bundle_dir) do
      Bundler.reset_settings_and_root!
      Bundler::Definition.build(
        File.join(bundle_dir, "Gemfile"),
        File.join(bundle_dir, "Gemfile.lock"),
        unlock
      )
    end
  end

  # (bundler_definition_spec.rb) the hash unlock names the gems it unlocks;
  # the expansion through the locked specs joins SpecSet#for (async) and so
  # is deferred to expand_gems_to_unlock!, run at the first awaited entry
  # point - here it is called (and joined) directly.
  def test_definition_unlocks_the_gems_named_in_the_hash_unlock
    defn = build_definition({gems: ["hello"]})
    defn.send(:expand_gems_to_unlock!).await
    assert_equal ["hello"], defn.instance_variable_get(:@gems_to_unlock).sort
  end

  def teardown
    FileUtils.rm_rf @bundle_dir if @bundle_dir
  end
end

class TestGemsBundlerMatching < Test::Unit::TestCase
  def index
    Bundler::Index.build do |i|
      i.add Bundler::LazySpecification.new("rake", Gem::Version.new("13.0"), "ruby")
      i.add Bundler::LazySpecification.new("rake", Gem::Version.new("13.1"), "x86_64-linux")
      i.add Bundler::LazySpecification.new("json", Gem::Version.new("2.6"), "ruby")
    end
  end

  # (bundler_matching_spec.rb) dependency_names joins a Stub spec's quick
  # fetch, so the name lists answer Promises.
  def test_index_lists_the_names_and_dependencies_it_holds
    idx = index
    assert_equal %w[json rake], idx.spec_names.sort
    assert_equal [], idx.dependency_names.await
    assert_equal [], idx.unmet_dependency_names.await
  end

  def test_index_prefers_the_incoming_spec_when_merging
    first = Bundler::Index.build do |i|
      i.add Bundler::LazySpecification.new("rake", Gem::Version.new("13.0"), "ruby")
    end
    second = Bundler::Index.build do |i|
      i.add Bundler::LazySpecification.new("rake", Gem::Version.new("13.0"), "ruby")
    end
    winner = second["rake"].first
    # merge! joins dependencies_eql? (the async quick fetch of a Stub's
    # runtime dependencies), so it is async itself
    first.merge!(second).await
    assert_equal winner.object_id, first["rake"].first.object_id
  end

  # (bundler_matching_spec.rb) from_spec reads the source spec's runtime
  # dependencies through the async validate/choose path.
  def test_lazy_specification_copies_the_metadata_of_a_real_specification
    gemspec = Gem::Specification.new do |s|
      s.name = "seam"
      s.version = "1.2.3"
      s.platform = "java"
      s.author = "tester"
      s.summary = "a seam"
      s.add_runtime_dependency "rake", ">= 11"
    end
    lazy = Bundler::LazySpecification.from_spec(gemspec).await
    assert_equal "seam-1.2.3-java", lazy.full_name
    assert_equal ["rake (>= 11)"], lazy.runtime_dependencies.map(&:to_s)
    assert_equal "    seam (1.2.3-java)\n    #{gemspec.runtime_dependencies.first.to_lock}\n", lazy.to_lock
  end

  # (bundler_matching_spec.rb) SpecSet#what_required joins the async
  # runtime_dependencies read; the topological order itself stays sync.
  def test_spec_set_sorts_rake_first_and_the_rest_topologically
    rake = Bundler::LazySpecification.new("rake", Gem::Version.new("13.0"), "ruby")
    app = Bundler::LazySpecification.new("app", Gem::Version.new("1.0"), "ruby")
    app.dependencies = [Gem::Dependency.new("rake", ">= 0")]
    set = Bundler::SpecSet.new([app, rake])
    assert_equal %w[rake app], set.to_a.map(&:name)
    assert_equal %w[app rake], set.what_required(rake).await.map(&:name)
  end
end

class TestGemsBundlerResolver < Test::Unit::TestCase
  # (bundler_resolver_spec.rb) SpecGroup#merge joins equivalent?, which
  # joins the async dependencies read; without the join the guard sees the
  # Promise as truthy and merges a non-equivalent group (resolver.rb's
  # all_specs_for awaits the merge call).
  def test_spec_group_merges_equivalent_groups_only
    one = Gem::Specification.new("g", "1.0")
    group = Bundler::Resolver::SpecGroup.new([one])
    twin = Bundler::Resolver::SpecGroup.new([Gem::Specification.new("g", "1.0")])
    other = Bundler::Resolver::SpecGroup.new([Gem::Specification.new("g", "2.0")])
    assert_equal true, group.merge(twin).await
    assert_equal false, group.merge(other).await
    # the equivalent spec dedupes through the union: specs are == by identity fields
    assert_equal 1, group.specs.size
  end
end

class TestGemsBundlerSettings < Test::Unit::TestCase
  # (bundler_settings_spec.rb) Settings#temporary joins its block's Promise
  # (a fetch inside the block is async), so it answers a Promise too.
  def test_settings_temporary_restores_the_previous_value
    settings = Bundler::Settings.new
    inside = settings.temporary("jobs" => "7") { settings[:jobs] }.await
    assert_equal 7, inside
    assert_nil settings[:jobs]
  end
end

class TestGemsBundlerSourceList < Test::Unit::TestCase
  # (bundler_sources_spec.rb) Source::Rubygems#specs joins the async fetch
  # chain (and the async Index#merge! walks), so the Index arrives through a
  # Promise even for the local-only implicit global source.
  def test_source_list_has_one_implicit_global_rubygems_source
    list = Bundler::SourceList.new
    assert_equal Bundler::Source::Rubygems, list.default_source.class
    assert_equal true, list.default_source.no_remotes?
    assert_equal true, list.implicit_global_source?
    assert_equal Bundler::Index, list.default_source.specs.await.class
  end
end
